import AppKit
import GitCore
import Synchronization

/// Pull requests in the sidebar, with a made-up GitHub that answers in the shape of the real one.
extension SnapshotChecks {
    nonisolated private static let requests = Mutex<[String]>([])

    static func clearPullRequests(model: RepoModel) {
        guard RepoModel.pullRequestSend != nil else { return }
        RepoModel.pullRequestSend = nil
        RepoModel.testOpenPullRequest = nil
        clearAccounts()
        model.sidebarSelection = .allBranches
        model.setPullRequestFilter(.open)
        model.pullRequestAccountChanged()
    }

    /// Without `account` GitHub has a private repository.
    static func seedPullRequests(model: RepoModel, account: Bool = true, isEmpty: Bool = false) async {
        clearPullRequests(model: model)
        model.sidebarSelection = .allBranches
        let source = model.branches.first { $0.isLocal && $0.name == "feature/design-tokens" }
        let list = isEmpty ? "[]" : pullRequests(head: source?.head ?? "")
        RepoModel.pullRequestSend = { request in
            let url = request.url!, body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            requests.withLock { $0.append(url.path()) }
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
        expect("the page behind a pull request", "\(model.page)", "localChanges")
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
            expect("↩", opened.joined(separator: " "), "128")
            for clicks in [1, 2] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { event(type, clicks: clicks).map { NSApp.postEvent($0, atStart: false) } }
            }
            await settle(0.8)
            expect("↩ and a double-click", opened.joined(separator: " "), "128 128")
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
            expect("the menu", titles.joined(separator: ", "), "Open in Browser, Copy Link, Copy Number, Copy Source Branch")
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
}
