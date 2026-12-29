import AppKit
import GitCore
import Synchronization

/// Pull requests in the sidebar, with a made-up GitHub that answers in the shape of the real one.
extension SnapshotChecks {
    nonisolated private static let requests = Mutex<[String]>([])
    /// What the made-up GitHub was told: comments as (author, text), and a title someone gave the pull request.
    nonisolated private static let said = Mutex<(comments: [(String, String)], title: String?)>(([], nil))

    static func clearPullRequests(model: RepoModel) {
        guard RepoModel.pullRequestSend != nil else { return }
        RepoModel.pullRequestSend = nil
        RepoModel.testOpenPullRequest = nil
        clearAccounts()
        model.sidebarSelection = .allBranches
        model.setPullRequestFilter(.open)
        model.pullRequestAccountChanged()
        model.pullRequestPages = []
        said.withLock { $0 = ([], nil) }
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
            expect("the menu", titles.joined(separator: ", "), "Open, Open in Browser, Copy Link, Copy Number, Copy Source Branch")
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
                     "startLine": NSNull(), "originalLine": line, "comments": ["nodes": comments]]
                }
                return json(["data": ["repository": ["pullRequest": ["reviewThreads": ["pageInfo": ["hasNextPage": false, "endCursor": NSNull()], "nodes": [
                    thread("T1", 12, false, [comment("M1", "carol", "Should this follow the 4 pt grid?", 6), comment("M2", "alice", "Yes, `12` is on it.", 5)]),
                    thread("T2", 30, true, [comment("M3", "carol", "Typo", 6)]),
                ]]]]]])
            }
            return nil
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
            if path.contains("/119/") {
                events += [["event": "merged", "node_id": "E8", "actor": user("carol"), "commit_id": "d4e5f6a7b8", "created_at": ago(2)],
                           ["event": "closed", "node_id": "E9", "actor": user("carol"), "created_at": ago(2)]]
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
        if number == 119 { (pull["state"], pull["merged_at"], pull["closed_at"]) = ("closed", ago(2), ago(2)) }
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
}
