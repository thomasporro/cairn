import AppKit
import GitCore
import Synchronization

/// Pull requests in the sidebar, with a made-up GitHub that answers in the shape of the real one.
extension SnapshotChecks {
    nonisolated private static let requests = Mutex<[String]>([])
    /// What the made-up GitHub was told: comments as (author, text), and a title someone gave the pull request.
    /// Commits for the Commits and Files tabs: the last one as GitHub names it, and the one bob reviewed.
    nonisolated private static let changes = Mutex<(head: String, reviewed: String)?>(nil)
    /// Files marked as viewed on GitHub, "-" for one that lost its mark.
    nonisolated private static let marked = Mutex<[String]>([])
    nonisolated private static let reviews = Mutex<[(event: String, body: String, commit: String)]>([])
    /// Comments on lines as "path side start-line body @commit", answers and resolved threads.
    nonisolated private static let lineComments = Mutex<[String]>([])
    /// The state GitHub tells, what it was asked to do, and if auto-merge is on or the pull request merged.
    nonisolated private static let merging = Mutex<(state: String, sent: [String], isAuto: Bool, isMerged: Bool)>(("CLEAN", [], false, false))
    /// What a new pull request was created with, and what was set on it afterwards.
    nonisolated private static let created = Mutex<(fields: [String: String], sent: [String])>(([:], []))
    nonisolated private static let said = Mutex<(comments: [(String, String)], title: String?)>(([], nil))

    static func clearPullRequests(model: RepoModel) {
        guard RepoModel.pullRequestSend != nil else { return }
        clearAzure(model: model)
        RepoModel.pullRequestSend = nil
        RepoModel.testOpenPullRequest = nil
        clearAccounts()
        for page in model.pullRequestPages { model.uiState.setPendingComments([], of: page.viewedKey) }
        model.sidebarSelection = .allBranches
        model.setPullRequestFilter(.open)
        model.pullRequestAccountChanged()
        model.pullRequestPages = []
        said.withLock { $0 = ([], nil) }
        changes.withLock { $0 = nil }
        marked.withLock { $0 = [] }
        reviews.withLock { $0 = [] }
        lineComments.withLock { $0 = [] }
        merging.withLock { $0 = ("CLEAN", [], false, false) }
        created.withLock { $0 = ([:], []) }
        PullRequestPageModel.testFetch = nil
    }

    /// Without `account` GitHub has a private repository.
    static func seedPullRequests(model: RepoModel, account: Bool = true, isEmpty: Bool = false) async {
        clearPullRequests(model: model)
        // One can be left from the last run.
        clearAccounts()
        model.sidebarSelection = .allBranches
        let source = model.branches.first { $0.isLocal && $0.name == "feature/design-tokens" }
        let list = isEmpty ? "[]" : pullRequests(head: source?.head ?? "")
        RepoModel.pullRequestSend = { request in
            let url = request.url!, body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            requests.withLock { $0.append(url.path()) }
            if let text = pageAnswer(url.path(), request.httpMethod ?? "GET", request.httpBody, list: list) {
                return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            var answer = (status: 200, text: "{}")
            if url.path().hasSuffix("/pulls") {
                answer = request.value(forHTTPHeaderField: "Authorization") == nil ? (404, "{}") : (200, list)
            } else if url.path() == "/user" {
                answer.text = #"{"login": "bob"}"#
            } else if body.contains("statusCheckRollup") {
                answer.text = #"{"data": {"nodes": ["# + [(128, "SUCCESS"), (127, "FAILURE"), (125, "PENDING")].map {
                    #"{"id": "PR_\#($0.0)", "commits": {"nodes": [{"commit": {"statusCheckRollup": {"state": "\#($0.1)"}}}]}}"#
                }.joined(separator: ",") + "]}}"
            } else {
                answer.text = #"{"data": {"nodes": [{"id": "PR_128", "reviewDecision": "APPROVED"}, {"id": "PR_127", "reviewDecision": "CHANGES_REQUESTED"}]}}"#
            }
            return (Data(answer.text.utf8), HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil)!)
        }
        if account { try? HostingAccountsModel.shared.add(provider: .github, host: "", organization: "", username: "bob", token: "test-token") }
        // The window's own refresh starts with the change of the key.
        model.pullRequestAccountChanged()
        for _ in 0..<50 where model.pullRequests.loaded == nil && model.pullRequestNotice == nil { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Too many requests, with the last list still there.
    static func limitPullRequests(model: RepoModel) async {
        RepoModel.pullRequestSend = { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["retry-after": "1800"])!)
        }
        // Needs a new answer, whatever the age of the last one.
        model.setPullRequestFilter(.recentlyClosed)
        for _ in 0..<50 where model.pullRequestNotice == nil { try? await Task.sleep(for: .milliseconds(100)) }
        model.setPullRequestFilter(.open)
    }

    private static func pullRequests(head: String) -> String {
        let items: [(Int, String, String, String, String, Bool, Double)] = [
            (128, "Move the design tokens to one file", "alice", "feature/design-tokens", "sourcegit-org/cairn-demo", false, 2),
            (127, "Keep the scroll position of the commit list when its filter changes", "bob", "fix/scroll", "bob/cairn-demo", true, 26),
            // The same name as the local branch, but in a fork.
            (125, "Update the documentation", "carol", "main", "carol/cairn-demo", false, 80),
            (119, "Add a Korean translation", "dave", "korean", "dave/cairn-demo", false, 700),
        ]
        return "[" + items.map { number, title, author, branch, repository, isDraft, hours in
            """
            {"number": \(number), "node_id": "PR_\(number)", "title": "\(title)", "body": null, "state": "open", "draft": \(isDraft), "merged_at": null,
            "user": {"login": "\(author)"}, "html_url": "https://github.com/sourcegit-org/cairn-demo/pull/\(number)",
            "head": {"ref": "\(branch)", "sha": "\(number == 128 ? head : "\(number)")", "repo": {"full_name": "\(repository)"}},
            "base": {"ref": "main", "sha": "b", "repo": {"full_name": "sourcegit-org/cairn-demo"}},
            "created_at": "2026-01-02T03:04:05Z", "updated_at": "\((Date.now - hours * 3600).formatted(.iso8601))", "labels": []}
            """
        }.joined(separator: ",") + "]"
    }

    /// Real keys and clicks on the first row, and how often GitHub is asked.
    static func checkPullRequests(model: RepoModel, window: NSWindow) async {
        func settle(_ seconds: Double = 0.4) async { try? await Task.sleep(for: .seconds(seconds)) }
        func tables(in view: NSView?) -> [NSTableView] {
            guard let view else { return [] }
            return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        func lists() -> Int { requests.withLock { $0.filter { $0.hasSuffix("/pulls") }.count } }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }

        let first = model.branches.filter { model.pullRequestsByBranch[$0.ref] != nil }.map(\.name).sorted()
        expect("branches with a badge", first.joined(separator: " "), "feature/design-tokens origin/feature/design-tokens")
        let commit = model.commits.first { model.pullRequestsByHead[$0.id] != nil }
        expect("the commit with a badge", commit?.subject ?? "none", "Add spacing scale tokens")

        var opened: [String] = []
        RepoModel.testOpenPullRequest = { opened.append($0.lastPathComponent) }
        let sidebar = tables(in: window.contentView).first { $0.convert($0.bounds, to: nil).minX < Layout.sidebarMin }
        model.sidebarSelection = .localChanges
        model.sidebarSelection = .pullRequest(128)
        await settle()
        expect("the page behind a selected pull request", "\(model.page)", "localChanges")
        if let sidebar, sidebar.selectedRow >= 0 {
            window.makeFirstResponder(sidebar)
            await settle(0.2)
            func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent? {
                let rect = sidebar.rect(ofRow: sidebar.selectedRow)
                return NSEvent.mouseEvent(
                    with: type, location: sidebar.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
                )
            }
            if let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            ) { window.sendEvent(key) }
            await settle()
            expect("↩", "\(model.page)", "pullRequest(128)")
            model.closePullRequest()
            expect("the page after Back", "\(model.page)", "localChanges")
            model.sidebarSelection = .pullRequest(128)
            await settle()
            for clicks in [1, 2] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { event(type, clicks: clicks).map { NSApp.postEvent($0, atStart: false) } }
            }
            await settle(0.8)
            expect("a double-click", "\(model.page)", "pullRequest(128)")
            if let item = model.selectedSidebarPullRequest { model.openPullRequestInBrowser(item) }
            expect("Open in Browser", opened.joined(separator: " "), "128")
            var titles: [String] = []
            let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
                nonisolated(unsafe) let menu = note.object as? NSMenu
                MainActor.assumeIsolated { if titles.isEmpty { titles = menu?.items.map(\.title).filter { !$0.isEmpty } ?? [] } }
            }
            // Without a menu on screen, AppKit takes only every other right click.
            for _ in 0..<3 where titles.isEmpty {
                event(.rightMouseDown, clicks: 1).map { NSApp.postEvent($0, atStart: false) }
                await settle()
            }
            NotificationCenter.default.removeObserver(observer)
            expect("the menu", titles.joined(separator: ", "), "Open, Open in Browser, Check Out, Check Out as Worktree…, Copy Link, Copy Number, Copy Source Branch")
        } else { failures.append("no selected row") }

        // The answer is under 30 seconds old.
        let before = lists()
        model.requestPullRequestRefresh()
        await settle()
        expect("requests for a second refresh", "\(lists() - before)", "0")
        // Off: also not for a new filter.
        let saved = AppSettings.shared.value.backgroundFetch
        AppSettings.shared.value.backgroundFetch = .off
        model.setPullRequestFilter(.recentlyClosed)
        model.pullRequestsChanged()
        await settle()
        expect("requests while the check for new commits is off", "\(lists() - before)", "0")
        AppSettings.shared.value.backgroundFetch = saved
        model.setPullRequestFilter(.mine)
        for _ in 0..<80 where model.shownPullRequests.isEmpty { await settle(0.1) }
        expect("mine", model.shownPullRequests.map(\.reference).joined(separator: " "), "#127")
        model.setPullRequestFilter(.open)
        expect("open again", "\(model.shownPullRequests.count)", "4")
        report("pull requests open, have a menu and are asked for only when allowed", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Page

    /// Opens the page of a pull request. `kind` is the end of the snapshot's name.
    static func openPullRequest(_ kind: String, model: RepoModel) async {
        await seedPullRequests(model: model)
        let number = switch kind { case "draft": 127; case "merged": 119; case "failing": 125; default: 128 }
        guard let item = model.pullRequests.open.first(where: { $0.number == number }) else { return report("pull request page", "no pull request: \(model.pullRequests.open.count) \(model.pullRequestNotice?.text ?? "no notice") loading=\(model.isLoadingPullRequests) context=\(model.pullRequestContext != nil)") }
        model.openPullRequest(item)
        for _ in 0..<50 where model.openPullRequestPage?.detail == nil { try? await Task.sleep(for: .milliseconds(100)) }
        if kind == "edit", let page = model.openPullRequestPage, let item = page.pullRequest { model.activeSheet = .editPullRequest(page, item) }
    }

    /// The answers for one pull request, nil for the rest.
    nonisolated private static func pageAnswer(_ path: String, _ method: String, _ body: Data?, list: String) -> String? {
        let sent = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func json(_ value: Any) -> String { (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
        func ago(_ hours: Double) -> String { (Date.now - hours * 3600).formatted(.iso8601) }
        if path.hasSuffix("/graphql") {
            let query = sent["query"] as? String ?? ""
            if query.contains("FileAsViewed") {
                let path = ((sent["variables"] as? [String: Any])?["input"] as? [String: Any])?["path"] as? String ?? ""
                marked.withLock { $0.append(query.contains("unmark") ? "-\(path)" : path) }
                return #"{"data": {}}"#
            }
            if query.contains("ReviewThread(") || query.contains("ReviewThreadReply(") {
                let input = (sent["variables"] as? [String: Any])?["input"] as? [String: Any] ?? [:]
                let what = query.contains("Reply(") ? "reply" : query.contains("unresolve") ? "unresolve" : "resolve"
                lineComments.withLock { $0.append("\(what) \(input["body"] ?? input["threadId"] ?? "")") }
                return #"{"data": {}}"#
            }
            if query.contains("mergeStateStatus viewerCanMergeAsAdmin") {
                let state = merging.withLock { $0.state }
                let number = (sent["variables"] as? [String: Any])?["number"] as? Int ?? 0
                let all = (try? JSONSerialization.jsonObject(with: Data(list.utf8))) as? [[String: Any]] ?? []
                let head = (all.first { $0["number"] as? Int == number }?["head"] as? [String: Any])?["sha"] ?? ""
                return json(["data": ["repository": [
                    "mergeCommitAllowed": true, "squashMergeAllowed": true, "rebaseMergeAllowed": true, "deleteBranchOnMerge": false,
                    "viewerDefaultMergeMethod": "MERGE", "viewerPermission": "ADMIN",
                    "pullRequest": [
                        "mergeStateStatus": state, "viewerCanMergeAsAdmin": state == "BLOCKED", "headRefOid": head, "viewerCanEnableAutoMerge": state == "BLOCKED",
                        "viewerCanUpdateBranch": false, "isMergeQueueEnabled": false, "reviewDecision": state == "BLOCKED" ? "REVIEW_REQUIRED" : "APPROVED",
                        "mergeTitle": "Merge pull request #\(number) from sourcegit-org/feature/design-tokens", "mergeBody": "Move the design tokens to one file",
                        "squashTitle": "Move the design tokens to one file (#\(number))", "squashBody": "* Add spacing scale tokens\n\n* Use the tokens in the sidebar",
                    ],
                ]]])
            }
            if query.contains("query Rules") {
                return #"{"data": {"repository": {"pullRequest": {"baseRef": {"refUpdateRule": {"requiredApprovingReviewCount": 2, "requiredStatusCheckContexts": ["Tests on macOS 26", "Deploy preview"], "requiresConversationResolution": true}}}}}}"#
            }
            if query.contains("AutoMerge(") {
                let isOn = query.contains("enablePullRequestAutoMerge(")
                merging.withLock { $0.isAuto = isOn; $0.sent.append(isOn ? "auto" : "no auto") }
                return #"{"data": {}}"#
            }
            if query.contains("viewer{login}") {
                return #"{"data": {"viewer": {"login": "bob"}, "repository": {"pullRequest": {"viewerCanUpdate": true, "viewerCanClose": true, "viewerCanReopen": false}}}}"#
            }
            if query.contains("closingIssuesReferences") {
                return json(["data": ["repository": ["pullRequest": ["closingIssuesReferences": ["nodes": [
                    ["number": 45, "title": "Colors differ between two pages", "url": "https://github.com/sourcegit-org/cairn-demo/issues/45", "repository": ["nameWithOwner": "sourcegit-org/cairn-demo"]],
                ]]]]]])
            }
            if query.contains("reviewThreads(") {
                func comment(_ id: String, _ login: String, _ text: String, _ hours: Double) -> [String: Any] {
                    ["id": id, "body": text, "createdAt": ago(hours), "url": NSNull(), "author": ["login": login],
                     "diffHunk": "@@ -1,3 +1,4 @@\n enum Space {\n-    static let small = 6\n+    static let small = 8\n+    static let medium = 12"]
                }
                func thread(_ id: String, _ line: Int, _ isResolved: Bool, _ comments: [[String: Any]]) -> [String: Any] {
                    ["id": id, "isResolved": isResolved, "isOutdated": isResolved, "path": "Sources/Tokens.swift", "diffSide": "RIGHT", "line": isResolved ? NSNull() : line,
                     "startLine": NSNull(), "originalLine": line, "resolvedBy": isResolved ? ["login": "alice"] : NSNull(), "comments": ["nodes": comments]]
                }
                return json(["data": ["repository": ["pullRequest": ["reviewThreads": ["pageInfo": ["hasNextPage": false, "endCursor": NSNull()], "nodes": [
                    thread("T1", 3, false, [comment("M1", "carol", "Should this follow the 4 pt grid?", 6), comment("M2", "alice", "Yes, `12` is on it.", 5)]),
                    thread("T2", 30, true, [comment("M3", "carol", "Typo", 6)]),
                ]]]]]])
            }
            return nil
        }
        if path.hasSuffix("/cairn-demo") { return #"{"permissions": {"push": true}}"# }
        if path.hasSuffix("/assignees") { return json(["alice", "bob", "carol", "dave"].map { ["login": $0] }) }
        if path.hasSuffix("/labels"), method == "GET" {
            return json([["name": "bug", "color": "d73a4a"], ["name": "design", "color": "5319e7"], ["name": "good first issue", "color": "7057ff"]])
        }
        if path.hasSuffix("/pulls"), method == "POST" {
            created.withLock { $0.fields = ["head", "base", "title", "body"].reduce(into: [:]) { $0[$1] = sent[$1] as? String } }
            return newPullRequest()
        }
        if path.contains("/130"), method != "GET" {
            created.withLock { $0.sent.append("\((sent["labels"] ?? sent["reviewers"] ?? sent["assignees"]) as? [String] ?? [])") }
            return "{}"
        }
        if path.hasSuffix("/pulls/130") { return newPullRequest() }
        if path.hasSuffix("/merge"), method == "PUT" {
            let head = ((try? JSONSerialization.jsonObject(with: Data(list.utf8))) as? [[String: Any]])?.first.flatMap { $0["head"] as? [String: Any] }?["sha"] as? String
            merging.withLock { $0.isMerged = true; $0.sent.append("\(sent["merge_method"] ?? "") \(sent["commit_title"] ?? "") \(sent["sha"] as? String == head)") }
            return "{}"
        }
        if path.contains("/git/refs/heads/"), method == "DELETE" {
            merging.withLock { $0.sent.append("delete \(path.components(separatedBy: "/heads/").last ?? "")") }
            return "{}"
        }
        if path.hasSuffix("/check-runs") {
            func run(_ name: String, _ conclusion: String?, _ seconds: Double) -> [String: Any] {
                ["name": name, "status": conclusion == nil ? "in_progress" : "completed", "conclusion": conclusion ?? NSNull(),
                 "html_url": "https://github.com/sourcegit-org/cairn-demo/runs/1", "started_at": ago(1), "completed_at": conclusion == nil ? NSNull() : ago(1 - seconds / 3600)]
            }
            let failing = path.contains("/125/")
            return json(["check_runs": [run("Build", "success", 95), run("Lint", "success", 12), run("Tests on macOS 26", failing ? "failure" : "success", 340)]
                + (failing ? [run("Deploy preview", nil, 0), run("Translations", "skipped", 1)] : [])])
        }
        if path.hasSuffix("/status") { return #"{"statuses": []}"# }
        if path.hasSuffix("/comments"), method == "POST" {
            said.withLock { $0.comments.append(("bob", sent["body"] as? String ?? "")) }
            return "{}"
        }
        if path.hasSuffix("/reviews"), method == "POST" {
            for item in sent["comments"] as? [[String: Any]] ?? [] {
                let place = "\(item["path"] ?? "") \(item["side"] ?? "") \(item["start_line"].map { "\($0)-" } ?? "")\(item["line"] ?? "")"
                lineComments.withLock { $0.append("\(place) \(item["body"] ?? "")") }
            }
            reviews.withLock { $0.append((sent["event"] as? String ?? "", sent["body"] as? String ?? "", sent["commit_id"] as? String ?? "")) }
            return "{}"
        }
        if path.hasSuffix("/timeline") {
            func user(_ login: String) -> [String: Any] { ["login": login] }
            var events: [[String: Any]] = [
                ["event": "committed", "node_id": "C1", "sha": "a1b2c3d4e5", "message": "Add spacing scale tokens", "author": ["name": "Alice Example"], "committer": ["date": ago(30)]],
                ["event": "committed", "node_id": "C2", "sha": "b2c3d4e5f6", "message": "Use the tokens in the sidebar\n\nDetails", "author": ["name": "Alice Example"], "committer": ["date": ago(29)]],
                ["event": "labeled", "node_id": "E1", "actor": user("alice"), "label": ["name": "design"], "created_at": ago(28)],
                ["event": "review_requested", "node_id": "E2", "actor": user("alice"), "requested_reviewer": user("carol"), "created_at": ago(28)],
                ["event": "commented", "node_id": "I1", "user": user("dave"), "body": "Looks good. Does it also fix #45, @alice?", "created_at": ago(20)],
                ["event": "reviewed", "node_id": "R1", "state": "commented", "body": "", "user": user("carol"), "submitted_at": ago(6)],
                ["event": "head_ref_force_pushed", "node_id": "F1", "actor": user("alice"), "commit_id": "c3d4e5f6a7", "created_at": ago(4)],
                ["event": "reviewed", "node_id": "R2", "state": "approved", "body": "Thanks!", "user": user("carol"), "submitted_at": ago(3)],
            ]
            if let reviewed = changes.withLock({ $0?.reviewed }) {
                events.append(["event": "reviewed", "node_id": "R3", "state": "commented", "body": "", "user": user("bob"), "commit_id": reviewed, "submitted_at": ago(3)])
            }
            if path.contains("/119/") {
                events += [["event": "merged", "node_id": "E8", "actor": user("carol"), "commit_id": "d4e5f6a7b8", "created_at": ago(2)],
                           ["event": "closed", "node_id": "E9", "actor": user("carol"), "created_at": ago(2)]]
            }
            for (index, review) in reviews.withLock({ $0 }).enumerated() {
                events.append(["event": "reviewed", "node_id": "S\(index)", "state": review.event == "APPROVE" ? "approved" : "changes_requested",
                               "body": review.body, "user": user("bob"), "commit_id": review.commit, "submitted_at": ago(0)])
            }
            for (index, comment) in said.withLock({ $0.comments }).enumerated() {
                events.append(["event": "commented", "node_id": "N\(index)", "user": user(comment.0), "body": comment.1, "created_at": ago(0)])
            }
            return json(events)
        }
        guard let number = path.split(separator: "/").last.flatMap({ Int($0) }), path.contains("/pulls/"),
              var pull = ((try? JSONSerialization.jsonObject(with: Data(list.utf8))) as? [[String: Any]])?.first(where: { $0["number"] as? Int == number }) else { return nil }
        if method == "PATCH" { said.withLock { $0.title = sent["title"] as? String ?? $0.title } }
        pull["title"] = said.withLock { $0.title } ?? pull["title"]
        pull["commits"] = 2
        pull["maintainer_can_modify"] = number == 125
        if let head = changes.withLock({ $0?.head }), var source = pull["head"] as? [String: Any] {
            source["sha"] = head
            (pull["head"], pull["commits"]) = (source, 3)
        }
        pull["labels"] = [["name": "design", "color": "5319e7"], ["name": "good first issue", "color": "7057ff"]]
        pull["assignees"] = [["login": "alice"]]
        pull["requested_teams"] = [["name": "Core"]]
        pull["body"] = """
        ## Why
        The sidebar and History used **different** spacing. This puts the tokens in one file, see a1b2c3d.

        ### How it works
        Every view reads `Space` and `Radius`, never a number of its own. The check `tools/grid-lint.sh` finds the ones that are left, and `swift test` runs with it.

        - [x] Spacing
        - [ ] Radius: cards, badges and `NSBezierPath` shapes, which take it as a number and so need the value at the zoom that is set now
          1. Cards
          2. Badges

        > Colors come later.

        ```swift
        enum Space {
            static let small = 8 // on the grid
        }
        ```

        | Token | Points |
        |---|---|
        | `small` | 8 |
        | `medium` | 12 |

        ![Before and after](https://example.com/shot.png)
        """
        if merging.withLock({ $0.isAuto }) { pull["auto_merge"] = ["merge_method": "squash"] }
        if number == 119 || (number == 128 && merging.withLock { $0.isMerged }) { (pull["state"], pull["merged_at"], pull["closed_at"]) = ("closed", ago(2), ago(2)) }
        return json(pull)
    }

    /// Reads, comments and edits on the page that is open.
    static func checkPullRequestPage(model: RepoModel, window: NSWindow) async {
        guard let page = model.openPullRequestPage, let item = page.pullRequest else { return report("pull request page", "not open") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        /// Waits for the answer to the last change.
        func loaded(_ isDone: () -> Bool) async { for _ in 0..<50 where !isDone() { try? await Task.sleep(for: .milliseconds(100)) } }

        page.comment = " Nice work "
        await page.sendComment(model)
        await loaded { page.detail?.items.last?.id == "N0" }
        expect("my comment", said.withLock { $0.comments.map(\.1).joined() }, "Nice work")
        expect("the field after it", page.comment, "")
        expect("news after my own comment", page.news.joined(), "")
        said.withLock { $0.comments.append(("alice", "Thank you")) }
        page.refresh()
        await loaded { !page.news.isEmpty }
        expect("news", page.news.joined(separator: " "), "N1")

        let opened = PullRequestText(item)
        var mine = opened
        mine.title = "My title"
        said.withLock { $0.title = "Their title" }
        let first = await page.save(mine, opened: opened, model)
        expect("a save over someone else's", "\(first.isSaved) \(first.theirs?.title ?? "") \(said.withLock { $0.title } ?? "")", "false Their title Their title")
        let second = await page.save(mine, opened: first.theirs ?? opened, model)
        await loaded { page.pullRequest?.title == "My title" }
        expect("a save after it", "\(second.isSaved) \(page.pullRequest?.title ?? "")", "true My title")

        let send = RepoModel.pullRequestSend
        RepoModel.pullRequestSend = { request in (Data(), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!) }
        page.comment = "Lost?"
        await page.sendComment(model)
        expect("a comment that failed", "\(page.comment) \(page.failure != nil)", "Lost? true")
        RepoModel.pullRequestSend = send
        (page.comment, page.failure) = ("", nil)

        // The pointer and a click on a link in the description.
        func texts(in view: NSView) -> [LinkedTextView] { (view as? LinkedTextView).map { [$0] } ?? view.subviews.flatMap(texts) }
        var clicked: [String] = []
        RepoModel.testOpenPullRequest = { clicked.append($0.absoluteString) }
        if let content = window.contentView, let text = texts(in: content).first(where: { $0.string.contains("#45") }),
           let storage = text.textStorage, let layout = text.layoutManager, let container = text.textContainer {
            let range = (storage.string as NSString).range(of: "#45")
            func isHand(at index: Int) -> Bool {
                NSCursor.arrow.set()
                let place = layout.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container)
                if let event = NSEvent.mouseEvent(
                    with: .mouseMoved, location: text.convert(NSPoint(x: place.midX, y: place.midY), to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
                ) { text.mouseMoved(with: event) }
                return NSCursor.current == .pointingHand
            }
            expect("the pointer over a link and over text", "\(isHand(at: range.location)) \(isHand(at: 0))", "true false")
            if let link = storage.attribute(.link, at: range.location, effectiveRange: nil) {
                text.clicked(onLink: link, at: range.location)
                expect("a click on a link", clicked.joined(), "\(link)")
            }
        } else { failures.append("no text with a link") }

        // The branch's own commit is in the repository, the other one only on the host.
        var opened2: [String] = []
        RepoModel.testOpenPullRequest = { opened2.append($0.absoluteString) }
        await model.openCommit("a1b2c3d", on: page.context)
        expect("a commit of the host", opened2.joined(), "https://github.com/sourcegit-org/cairn-demo/commit/a1b2c3d")
        await model.openCommit(String(item.source.sha.prefix(8)), on: page.context)
        expect("a commit in the repository", "\(model.page) \(model.selectedCommit == item.source.sha)", "allBranches true")
        model.openPullRequest(page)
        report("pull request page comments, edits and links", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Commits and files

    /// Three commits on no branch, made without touching the files on disk. The newest first.
    private static func makeCommits(in url: URL) async throws -> [String] {
        let index = ["GIT_INDEX_FILE": url.appendingPathComponent(".git/cairn-test-index").path]
        func git(_ args: [String], input: String? = nil, env: [String: String] = [:]) async throws -> String {
            try await Git.run(args, in: url, extraEnv: index.merging(env) { $1 }, input: input).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var parent = try await git(["rev-parse", "main~2"]), commits: [String] = []
        _ = try await git(["read-tree", parent])
        let steps: [(message: String, name: String, files: [(String, String)])] = [
            ("Add spacing scale tokens", "Alice Example", [
                ("Sources/Tokens.swift", "enum Space {\n    static let small = 6\n    static let medium = 12\n}\n"), (".gitattributes", "*.lock linguist-generated\n"),
            ]),
            ("Use the tokens in the sidebar\n\nThe rows had their own numbers, so they did not line up with History.\nNow both read the same tokens.", "Alice Example", [
                ("Sources/Sidebar/SidebarRow.swift", "struct SidebarRow {\n    let inset = Space.small\n    let gap = Space.medium\n}\n"),
                ("Sources/Sidebar/SidebarHeader.swift", "struct SidebarHeader {\n    let inset = Space.medium\n}\n"),
            ]),
            ("Put the tokens on the 4 pt grid", "Carol Example", [
                ("Sources/Tokens.swift", "enum Space {\n    static let small = 8\n    static let medium = 12\n    static let large = 16\n}\n"),
                ("Tokens.lock", "version 1\n"), ("CHANGELOG.md", "# Changelog\n\n- All pages use the same spacing\n"),
            ]),
        ]
        for (number, step) in steps.enumerated() {
            for (path, text) in step.files {
                _ = try await git(["update-index", "--add", "--cacheinfo", "100644,\(try await git(["hash-object", "-w", "--stdin"], input: text)),\(path)"])
            }
            let date = "2026-01-0\(number + 2)T09:3\(number):00Z", email = "\(step.name.prefix { $0 != " " }.lowercased())@example.com"
            parent = try await git(["commit-tree", try await git(["write-tree"]), "-p", parent], input: step.message, env: [
                "GIT_AUTHOR_NAME": step.name, "GIT_AUTHOR_EMAIL": email, "GIT_AUTHOR_DATE": date,
                "GIT_COMMITTER_NAME": step.name, "GIT_COMMITTER_EMAIL": email, "GIT_COMMITTER_DATE": date,
            ])
            commits.insert(parent, at: 0)
        }
        return commits
    }

    static func openPullRequestChanges(_ name: String, model: RepoModel) async {
        guard let url = model.url, let commits = try? await makeCommits(in: url) else { return report("commits for \(name)", "not made") }
        await seedPullRequests(model: model)
        changes.withLock { $0 = (name.hasSuffix("outdated") ? String(repeating: "f", count: 40) : commits[0], commits[1]) }
        PullRequestPageModel.testFetch = { _, refspecs, _, repo in
            for (refspec, sha) in zip(refspecs, [commits[0], "main"]) {
                _ = try await Git.run(["update-ref", String(refspec.split(separator: ":")[1]), sha], in: repo)
            }
        }
        guard let item = model.pullRequests.open.first(where: { $0.number == 128 }) else { return report(name, "no pull request") }
        model.openPullRequest(item)
        guard let page = model.openPullRequestPage else { return }
        page.tab = name == "pr-commits" ? .commits : .files
        for _ in 0..<80 where page.shownRange.flatMap({ page.files[$0] }) == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let files = page.files[.all] else { return }
        // One seen as it is, one seen before it changed.
        let key = RepoUIState.viewedKey(128, on: page.context)
        for path in files.files.map(\.path) { model.uiState.setViewed(path, nil, of: key) }
        model.uiState.setViewed("Sources/Sidebar/SidebarRow.swift", files.blobs["Sources/Sidebar/SidebarRow.swift"], of: key)
        model.uiState.setViewed("CHANGELOG.md", "old", of: key)
        page.selectedFile = name.hasSuffix("outdated") ? "Tokens.lock" : "Sources/Tokens.swift"
        guard !name.hasSuffix("files"), !name.hasSuffix("outdated") else { return }

        func own(_ start: Int, _ end: Int, _ code: String, _ body: String, commit: String) -> PendingComment {
            var comment = PendingComment(path: "Sources/Tokens.swift", range: DiffLineRange(side: .right, start: start, end: end, code: code, ids: []), commit: commit)
            comment.body = body
            return comment
        }
        page.closeDraft()
        model.uiState.setPendingComments([], of: key)
        switch name {
        case "pr-files-thread":
            model.uiState.setPendingComments([own(4, 4, "    static let large = 16", "Do we need `large` already?", commit: files.end)], of: key)
        case "pr-files-outdated-thread":
            // Line 2 changed in the newest commit, line 3 did not.
            model.uiState.setPendingComments([
                own(2, 2, "    static let small = 6", "Why 6?", commit: commits[1]), own(3, 3, "    static let medium = 12", "This one stays.", commit: commits[1]),
            ], of: key)
        default:
            page.write(on: own(2, 3, "    static let small = 8\n    static let medium = 12", "", commit: files.end))
            if name.hasSuffix("suggestion") {
                page.suggestChange()
                page.draftText = "Same order as in the design file:\n" + page.draftText
            }
        }
        // The diff, its comments and the ones placed again.
        try? await Task.sleep(for: .seconds(1))
    }

    /// The "+" with a real mouse, pending comments, answers, and what GitHub gets.
    static func checkLineComments(model: RepoModel, window: NSWindow) async {
        guard let page = model.openPullRequestPage, let files = page.files[.all] else { return report("comments on lines", "not loaded") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        func settle(_ seconds: Double = 0.4) async { try? await Task.sleep(for: .seconds(seconds)) }
        func place() -> String { page.draft.map { "\($0.side.rawValue) \($0.startLine)-\($0.line)" } ?? "none" }
        func scrolls(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        page.closeDraft()
        await settle()

        // The diff is the scroll view furthest to the right that is not a table.
        let diff = window.contentView.map(scrolls)?.filter { !($0.documentView is NSTableView) && !($0.documentView is NSTextView) && $0.frame.height > 100 }
            .max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        let rows = (DiffLineFrames.latest?.frames ?? [:]).values.sorted { $0.minY < $1.minY }
        if let document = diff?.documentView, rows.count == 5 {
            func mouse(_ type: NSEvent.EventType, _ row: Int, _ flags: NSEvent.ModifierFlags = []) {
                let point = NSPoint(x: rows[row].minX + 12, y: document.isFlipped ? rows[row].midY : document.bounds.height - rows[row].midY)
                NSEvent.mouseEvent(
                    with: type, location: document.convert(point, to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ).map { NSApp.postEvent($0, atStart: false) }
            }
            mouse(.leftMouseDown, 1); await settle(0.1); mouse(.leftMouseUp, 1)
            await settle()
            expect("a click on +", place(), "RIGHT 2-2")
            page.closeDraft()
            await settle()
            mouse(.leftMouseDown, 0); await settle(0.1); mouse(.leftMouseDragged, 1); await settle(0.1); mouse(.leftMouseDragged, 2); await settle(0.1); mouse(.leftMouseUp, 2)
            await settle()
            expect("a drag over three lines", place(), "RIGHT 1-3")
        } else { failures.append("no lines in the diff: \(rows.count)") }

        // Moving the box keeps its text.
        page.draftText = "Only this"
        let three = page.draft
        if var one = three { (one.startLine, one.line, one.code) = (2, 2, "    static let small = 8"); page.write(on: one) }
        expect("the box after a move", "\(place()) \(page.draftText)", "RIGHT 2-2 Only this")
        await page.sendDraft(model)
        expect("a single comment", lineComments.withLock { $0.joined(separator: "|") }, "Sources/Tokens.swift RIGHT 2 Only this")
        expect("the box after it", "\(place()) \(page.failure ?? "")", "none ")

        if let three { page.write(on: three) }
        page.draftText = "First"
        page.addDraft(model)
        expect("pending", "\(page.pending(model).map(\.body)) \(place()) \(page.commentCount("Sources/Tokens.swift", model))", #"["First"] none 4"#)
        if let first = page.pending(model).first { page.edit(first) }
        page.draftText = "Changed"
        page.addDraft(model)
        // One whose line is gone.
        page.write(on: PendingComment(
            path: "Sources/Tokens.swift", range: DiffLineRange(side: .right, start: 2, end: 2, code: "gone", ids: []), commit: files.end
        ))
        page.draftText = "Lost?"
        page.addDraft(model)
        expect("not sent yet", "\(lineComments.withLock { $0.count })", "1")
        lineComments.withLock { $0 = [] }
        reviews.withLock { $0 = [] }
        page.openReview(model)
        page.verdict = .comment
        await page.sendReview(model)
        expect("the comments of the review", lineComments.withLock { $0.joined(separator: "|") }, "Sources/Tokens.swift RIGHT 1-3 Changed")
        expect("the text of the review", reviews.withLock { $0.first?.body ?? "none" }, "`Sources/Tokens.swift`, line 2:\n\n```\ngone\n```\n\nLost?")
        expect("after the review", "\(page.pending(model).count) \(page.isReviewing) \(page.reviewFailure ?? "")", "0 false ")

        lineComments.withLock { $0 = [] }
        if let thread = page.threads.first {
            page.replies[thread.id] = "Done"
            await page.reply(to: thread, model)
            _ = await page.setResolved(true, thread, model)
            expect("an answer", "\(lineComments.withLock { $0.joined(separator: "|") }) \(page.replies.count)", "reply Done|resolve T1 0")
        } else { failures.append("no thread") }
        model.toasts = []
        report("comments on lines: click, drag, pending, review and answers", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    /// Keys, menu commands and the parts to compare.
    static func checkPullRequestFiles(model: RepoModel, window: NSWindow) async {
        guard let page = model.openPullRequestPage, let files = page.files[.all] else { return report("pull request files", "not loaded") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        func settle(_ isDone: () -> Bool) async { for _ in 0..<40 where !isDone() { try? await Task.sleep(for: .milliseconds(100)) } }
        func tables(in view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables) }
        func paths(_ range: PullRequestRange) -> String { page.files[range]?.files.map { ($0.path as NSString).lastPathComponent }.joined(separator: " ") ?? "none" }

        expect("all files", paths(.all), ".gitattributes CHANGELOG.md SidebarHeader.swift SidebarRow.swift Tokens.swift Tokens.lock")
        expect("viewed", "\(page.viewedCount(in: files, model))", "1")
        // The file list is right of the sidebar.
        let list = window.contentView.map(tables)?.first { $0.convert($0.bounds, to: nil).minX > Layout.sidebarMin / 2 && $0.selectedRow >= 0 }
        if let list {
            window.makeFirstResponder(list)
            for count in 1...2 {
                if let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9
                ) { window.sendEvent(key) }
                await settle { marked.withLock { $0.count } == count }
                expect("viewed after V \(count)", "\(page.viewedCount(in: files, model)) \(page.selectedFile ?? "")", "\(count == 1 ? 2 : 1) Sources/Tokens.swift")
            }
            expect("marks on GitHub", marked.withLock { $0.joined(separator: " ") }, "Sources/Tokens.swift -Sources/Tokens.swift")
        } else { failures.append("no file list") }

        model.requestStepCommitFile(delta: 1)
        await settle { page.selectedFile != "Sources/Tokens.swift" }
        // The tree has the folders first.
        expect("the next file", page.selectedFile ?? "", ".gitattributes")
        page.range = .sinceReview(page.detail?.reviewed ?? "")
        await settle { page.files[page.range] != nil }
        expect("since the last review", paths(page.range), "CHANGELOG.md Tokens.swift Tokens.lock")
        model.showCommitDetailTab(.changes)
        await settle { page.selectedCommit.map { page.files[.commit($0)] != nil } == true }
        expect("the Commits tab", "\(page.tab) \(page.selectedCommit.map { paths(.commit($0)) } ?? "")", "commits CHANGELOG.md Tokens.swift Tokens.lock")
        model.showCommitDetailTab(.info)
        expect("the Conversation tab", "\(page.tab)", "conversation")

        // It is on no branch, so History has no row for it.
        var opened: [String] = []
        RepoModel.testOpenPullRequest = { opened.append($0.lastPathComponent) }
        if let sha = page.changes?.head { await model.openCommit(sha, on: page.context); expect("a commit on no branch", opened.joined(), sha) }
        RepoModel.testOpenPullRequest = nil

        // A failed fetch keeps what is there.
        PullRequestPageModel.testFetch = { _, _, _, _ in throw PullRequestError.validation(message: "no network") }
        page.tab = .files
        page.getChanges()
        await settle { page.changesFailure != nil }
        expect("after a failed fetch", "\(page.changesFailure ?? "") \(page.changes != nil)", "no network true")
        report("pull request files: viewed, ranges, tabs and a failed fetch", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Review

    static func openReview(isOwn: Bool, model: RepoModel) async {
        await openPullRequest(isOwn ? "draft" : "conversation", model: model)
        guard let page = model.openPullRequestPage else { return }
        page.openReview(model)
        guard !isOwn else { return }
        page.reviewText = "The spacing looks right now. Please also check the `Radius` tokens."
        page.verdict = .requestChanges
        // A push while the popover is open.
        changes.withLock { $0 = (String(repeating: "f", count: 40), "") }
        page.refresh()
        for _ in 0..<50 where !page.hasNewCommits { try? await Task.sleep(for: .milliseconds(100)) }
    }

    static func checkReview(model: RepoModel) async {
        guard let page = model.openPullRequestPage, let old = page.seen else { return report("review", "not open") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        let text = page.reviewText, send = RepoModel.pullRequestSend

        RepoModel.pullRequestSend = { request in (Data(), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!) }
        await page.sendReview(model)
        expect("a review that failed", "\(page.isReviewing) \(page.reviewText == text) \(page.reviewFailure != nil) \(page.failure == nil)", "true true true true")
        RepoModel.pullRequestSend = send

        // The warning is up, and the review still goes to the commit the user has seen.
        await page.sendReview(model)
        for _ in 0..<50 where page.detail?.items.last?.id != "S0" { try? await Task.sleep(for: .milliseconds(100)) }
        expect("the review", reviews.withLock { $0.map { "\($0.event) \($0.body == text) \($0.commit == old)" }.joined() }, "REQUEST_CHANGES true true")
        expect("after it", "\(page.isReviewing) \(page.reviewText.isEmpty) \(page.detail?.reviewers.first { $0.name == "bob" }?.review == .changesRequested)", "false true true")
        expect("the message", model.toasts.last?.title ?? "", "Requested changes on #128")

        page.showNewChanges()
        expect("Review New Changes", "\(page.tab) \(page.range == .sinceReview(old)) \(page.hasNewCommits)", "files true false")
        model.toasts = []
        report("a review is sent for the commit the user has seen", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Merge

    static func openMerge(_ name: String, model: RepoModel) async {
        await openPullRequest(name == "pr-merge-blocked" ? "failing" : "conversation", model: model)
        guard let page = model.openPullRequestPage, let item = page.pullRequest else { return }
        model.uiState.pullRequestMergeMethod = nil
        if name == "pr-merge-auto" {
            merging.withLock { $0.isAuto = true }
            page.refresh()
            for _ in 0..<50 where page.pullRequest?.isAutoMergeOn != true { try? await Task.sleep(for: .milliseconds(100)) }
            return
        }
        merging.withLock { $0.state = name.hasSuffix("blocked") ? "BLOCKED" : name.hasSuffix("conflicts") ? "DIRTY" : "CLEAN" }
        model.activeSheet = .mergePullRequest(page, item)
        for _ in 0..<50 where page.mergeOptions == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Everything but git's fetch, which would go to the network.
    static func checkMerge(model: RepoModel) async {
        guard let page = model.openPullRequestPage, let item = page.pullRequest else { return report("merge", "not open") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        func sent() -> String { merging.withLock { let all = $0.sent.joined(separator: "|"); $0.sent = []; return all } }
        PullRequestPageModel.testFetch = { _, _, _, _ in }
        model.activeSheet = nil
        expect("what blocks it", page.blockers(item).map(\.text).joined(), "")
        let merge = PullRequestMerge(method: .squash, sha: item.source.sha, title: "T", message: "M")

        let send = RepoModel.pullRequestSend
        RepoModel.pullRequestSend = { request in (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!) }
        let failed = await page.merge(merge, item, deletesBranch: true, model)
        expect("a merge after a push", "\(failed) \(page.mergeFailure ?? "") \(page.failure ?? "none")", "false New commits were pushed, review them first. none")
        RepoModel.pullRequestSend = send
        expect("nothing sent", sent(), "")

        _ = await page.setAutoMerge(merge, item, model)
        for _ in 0..<50 where page.pullRequest?.isAutoMergeOn != true { try? await Task.sleep(for: .milliseconds(100)) }
        expect("auto-merge", "\(sent()) \(page.pullRequest?.isAutoMergeOn == true)", "auto true")
        _ = await page.setAutoMerge(nil, item, model)
        for _ in 0..<50 where page.pullRequest?.isAutoMergeOn != false { try? await Task.sleep(for: .milliseconds(100)) }
        expect("no auto-merge", "\(sent()) \(page.pullRequest?.isAutoMergeOn == false)", "no auto true")

        model.toasts = []
        let isMerged = await page.merge(merge, item, deletesBranch: true, model)
        for _ in 0..<50 where page.pullRequest?.state != .merged || model.toasts.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        expect("the merge", "\(isMerged) \(sent())", "true squash T true|delete feature/design-tokens")
        let toast = model.toasts.last
        expect("after it", "\(page.pullRequest?.state == .merged) \(page.canMerge) \(model.uiState.pullRequestMergeMethod ?? "")", "true false squash")
        expect("the message", "\(toast?.title ?? "") \(toast?.action?.title ?? "none") \(toast?.secondAction?.title ?? "none")", "Merged #128 into main Pull main… Delete Local Branch")
        // A branch that went on is not deleted.
        await model.deleteMergedBranch(item.source.name, sha: "another")
        expect("a branch with other commits", "\(model.branches.contains { $0.isLocal && $0.name == item.source.name })", "true")
        model.toasts = []
        report("merge: a push meanwhile, auto-merge, the branch and what comes next", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Check out

    /// The fork whose author allows edits, or as a worktree the one that does not, with other commits in the local branch.
    static func openCheckout(asWorktree: Bool, model: RepoModel) async {
        guard let url = model.url, let commits = try? await makeCommits(in: url) else { return report("commits for a checkout", "not made") }
        let branch = "pr/119-korean"
        _ = try? await Git.run(asWorktree ? ["branch", "-f", branch, "main"] : ["branch", "-D", branch], in: url)
        await model.reload()
        await openPullRequest(asWorktree ? "merged" : "failing", model: model)
        PullRequestPageModel.testFetch = { _, refspecs, _, repo in
            for refspec in refspecs { _ = try await Git.run(["update-ref", String(refspec.split(separator: ":")[1]), commits[0]], in: repo) }
        }
        guard let page = model.openPullRequestPage, let item = page.pullRequest else { return report("a checkout", "no page") }
        await model.checkOut(item, on: page.context, asWorktree: asWorktree)
        if model.activeSheet == nil { report("the sheet of a checkout", model.toasts.last?.message ?? "not open") }
        try? await Task.sleep(for: .milliseconds(300))
        if asWorktree { _ = try? await Git.run(["branch", "-D", branch], in: url) }
    }

    /// In worktrees, so that the files of the other pages stay as they are.
    static func checkCheckout(model: RepoModel) async {
        guard let url = model.url, case .checkOutPullRequest(let request) = model.activeSheet else { return report("check out", "no sheet") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        func git(_ args: String...) async -> String { ((try? await Git.run(args, in: url)) ?? "failed").trimmingCharacters(in: .whitespacesAndNewlines) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-pr-\(UUID().uuidString)").path
        let branch = "pr/125-main", head = await git("rev-parse", "HEAD"), context = model.pullRequestContext
        model.activeSheet = nil
        model.toasts = []
        do {
            expect("the checkout", "\(try await model.run(request, worktree: folder))", "true")
        } catch { failures.append("\(error)") }
        expect("the branch", await git("for-each-ref", "--format=%(upstream:short)", "refs/heads/\(branch)"), "carol/main")
        expect("its badge", "\(model.pullRequestsByBranch["refs/heads/\(branch)"]?.number ?? 0)", "125")
        expect("the toast", model.toasts.last?.title ?? "none", "Checked Out #125")
        expect("this folder", "\(await git("rev-parse", "HEAD") == head) \(model.pullRequestContext == context)", "true true")
        // A branch is in one folder only.
        await model.checkOut(request.item, on: request.context, asWorktree: false)
        expect("a second time", "\(model.toasts.last?.message.contains("Already checked out") == true) \(model.activeSheet == nil)", "true true")

        // A copy has nowhere to push to.
        _ = await git("branch", "pr/119-korean", "main")
        await model.reload()
        let copy = model.branches.first { $0.isLocal && $0.name == "pr/119-korean" }
        expect("a copy", "\(copy.flatMap { model.pullRequestsByBranch[$0.ref]?.isCopy($0) } == true)", "true")

        _ = await git("worktree", "remove", "--force", folder)
        _ = await git("branch", "-D", branch, "pr/119-korean")
        _ = await git("remote", "remove", "carol")
        await model.reload()
        model.toasts = []
        report("check out a pull request: the fork, its branch, badge and folder", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }

    // MARK: Create

    nonisolated private static func newPullRequest() -> String {
        let fields = created.withLock { $0.fields }, title = fields["title"] ?? "", head = fields["head"] ?? ""
        return """
        {"number": 130, "node_id": "PR_130", "title": "\(title)", "body": null, "state": "open", "draft": false, "merged_at": null, "user": {"login": "bob"},
        "html_url": "https://github.com/sourcegit-org/cairn-demo/pull/130", "head": {"ref": "\(head)", "sha": "130", "repo": {"full_name": "sourcegit-org/cairn-demo"}},
        "base": {"ref": "main", "sha": "b", "repo": {"full_name": "sourcegit-org/cairn-demo"}}, "created_at": "2026-01-02T03:04:05Z",
        "updated_at": "\(Date.now.formatted(.iso8601))", "labels": []}
        """
    }

    private static let newBranch = "feature/spacing-scale"

    static func openCreate(_ name: String, model: RepoModel) async {
        guard let url = model.url, let commits = try? await makeCommits(in: url) else { return report("commits for a new pull request", "not made") }
        _ = try? await Git.run(["branch", "-f", newBranch, commits[0]], in: url)
        let pushed = "refs/remotes/origin/\(newBranch)"
        _ = try? await Git.run(name.hasSuffix("not-pushed") ? ["update-ref", "-d", pushed] : ["update-ref", pushed, commits[0]], in: url)
        await model.reload()
        await seedPullRequests(model: model, account: !name.hasSuffix("no-account"))
        guard let branch = model.branches.first(where: { $0.isLocal && $0.name == newBranch }) else { return report("a new pull request", "no branch") }
        model.createPullRequest(from: branch)
        guard case .createPullRequest(let new) = model.activeSheet else { return report("the sheet of a new pull request", "not open") }
        for _ in 0..<80 where new.draft == nil || new.hasAccount == nil || (new.hasAccount == true && new.choices == nil) { try? await Task.sleep(for: .milliseconds(100)) }
        if name == "pr-create-sheet" {
            (new.reviewers, new.labels) = (["alice", "carol"], ["design"])
        } else if name.hasSuffix("popover") {
            new.reviewers = ["carol"]
            try? await Task.sleep(for: .milliseconds(500))
            new.openList = "Reviewers"
        }
        try? await Task.sleep(for: .milliseconds(300))
        // The next page starts without them.
        _ = try? await Git.run(["update-ref", "-d", pushed], in: url)
        if !name.hasSuffix("not-pushed") { _ = try? await Git.run(["branch", "-D", newBranch], in: url) }
        // "Copy Saved", from the branches made here.
        try? await Task.sleep(for: .milliseconds(300))
        model.toasts = []
    }

    /// Pushes to a folder in place of GitHub, and creates.
    static func checkCreate(model: RepoModel) async {
        guard let url = model.url, case .createPullRequest(let new) = model.activeSheet else { return report("create a pull request", "no sheet") }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) { if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") } }
        func git(_ args: String...) async -> String { ((try? await Git.run(args, in: url)) ?? "failed").trimmingCharacters(in: .whitespacesAndNewlines) }
        let server = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-pr-server-\(UUID().uuidString).git")
        defer { try? FileManager.default.removeItem(at: server) }
        _ = await git("init", "-q", "--bare", server.path)
        _ = await git("config", "remote.origin.pushurl", server.path)
        await model.reload()

        expect("what Cairn wrote", "\(new.text.title)|\(new.text.body)", "Spacing scale|- Extract diff line formatting helper\n- Add spacing scale tokens\n- Use the tokens in the sidebar\n- Put the tokens on the 4 pt grid")
        new.text.title = "Spacing"
        new.keep(model)
        expect("the kept text", model.uiState.pullRequestDraft(of: new.route)?.text.title ?? "none", "Spacing")

        let send = RepoModel.pullRequestSend
        RepoModel.pullRequestSend = { request in
            if request.httpMethod == "POST", request.url?.path().hasSuffix("/pulls") == true {
                return (Data(#"{"message": "Validation Failed", "errors": [{"message": "Not today"}]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!)
            }
            return try await send!(request)
        }
        await new.create(model)
        RepoModel.pullRequestSend = send
        expect("after a refusal", "\(new.failure.map { "\($0)" } ?? "none") \(new.text.title) \(new.step == nil) \(model.activeSheet != nil)", "Validation Failed\nNot today Spacing true true")
        expect("the push", "\(await git("for-each-ref", "--format=%(upstream:short)", "refs/heads/\(newBranch)")) \(new.draft?.push == PullRequestDraft.Push.none)", "origin/\(newBranch) true")

        (new.reviewers, new.labels) = (["alice"], ["design"])
        await new.create(model)
        let sent = created.withLock { $0 }
        expect("what GitHub got", "\(sent.fields["head"] ?? "") \(sent.fields["base"] ?? "") \(sent.fields["title"] ?? "") \(sent.sent.joined(separator: " "))", #"feature/spacing-scale main Spacing ["design"] ["alice"]"#)
        expect("after it", "\(model.activeSheet == nil) \(model.page) \(model.uiState.pullRequestDraft(of: new.route) == nil)", "true pullRequest(130) true")
        expect("the toast", "\(model.toasts.last?.title ?? "none") \(model.toasts.last?.action?.title ?? "none")", "Created Pull Request #130 Copy Link")

        // This one has a pull request.
        if let branch = model.branches.first(where: { $0.isLocal && $0.name == "feature/design-tokens" }), let route = model.pullRequestRoute(from: branch) {
            let other = NewPullRequestModel(route: route, branch: branch)
            await other.load(model)
            await other.load(model)
            expect("one that exists", "\(other.existing?.number ?? 0) \(other.canCreate)", "128 false")
        } else { failures.append("no branch with a pull request") }

        _ = await git("config", "--unset", "remote.origin.pushurl")
        _ = await git("branch", "-D", newBranch)
        _ = await git("update-ref", "-d", "refs/remotes/origin/\(newBranch)")
        model.closePullRequest()
        await model.reload()
        model.toasts = []
        report("create a pull request: push, a refusal, the reviewers and what comes next", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }
}
