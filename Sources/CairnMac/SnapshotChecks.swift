import AppKit
import GitCore
import Synchronization
import SwiftUI

/// Self-checks of milestone M9, run by `Snapshot` on throwaway repositories.
@MainActor
enum SnapshotChecks {
    /// A repository of its own with one commit, and a model that shares nothing with the tabs.
    static func probe(_ name: String) async throws -> (model: RepoModel, url: URL) {
        let url = URL(fileURLWithPath: "/tmp/Cairn-seed-\(name)")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        _ = try await Git.run(["init", "--initial-branch=main"], in: url)
        _ = try await Git.run(["config", "user.name", "Alex Rivera"], in: url)
        _ = try await Git.run(["config", "user.email", "alex@cairn.dev"], in: url)
        _ = try await Git.run(["config", "commit.gpgsign", "false"], in: url)
        try write("one\n", to: "a.txt", in: url)
        _ = try await Git.run(["add", "-A"], in: url)
        _ = try await Git.run(["commit", "-m", "First"], in: url)
        let stores = url.appendingPathComponent(".git/cairn-test")
        try FileManager.default.createDirectory(at: stores, withIntermediateDirectories: true)
        let model = RepoModel(
            recentStore: RecentRepositoryStore(fileURL: stores.appendingPathComponent("recent.json")),
            uiStateStore: RepoUIStateStore(fileURL: stores.appendingPathComponent("ui.json"))
        )
        model.openRepository(url)
        await model.reload()
        return (model, url)
    }

    static func write(_ text: String, to path: String, in repo: URL) throws {
        try text.write(to: repo.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    static func report(_ name: String, _ failure: String?) {
        print("SELF \(name): \(failure.map { "FAIL \($0)" } ?? "PASS")")
    }

    /// The pane has a hosting view of its own, which must follow the app from light to dark.
    static func checkPaneIsDark(_ shot: String) {
        let name = "the pane follows the app to dark"
        guard let data = FileManager.default.contents(atPath: shot), let image = NSBitmapImageRep(data: data),
              let color = image.colorAt(x: image.pixelsWide * 2 / 5, y: image.pixelsHigh * 2 / 5)
        else { return report(name, "no snapshot") }
        report(name, color.brightnessComponent < 0.5 ? nil : "brightness \(color.brightnessComponent)")
    }

    /// Commit, Commit with Auto-Stage, and Commit and Push all sign off and skip a failing hook.
    static func checkCommitOptions() async {
        let name = "commit options apply to every way to commit"
        do {
            let (model, url) = try await probe("commit-options")
            defer { model.closeRepository() }
            let hook = url.appendingPathComponent(".git/hooks/pre-commit")
            try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)

            func attempt(_ message: String, _ commit: () async -> Void) async throws -> Bool {
                try write("\(message)\n", to: "a.txt", in: url)
                await model.loadLocalChanges()
                await model.stageAll()
                model.commitMessage = message
                await commit()
                let head = try await CommitCommand.loadFullMessage(in: url)
                return head.hasPrefix(message) && head.contains("Signed-off-by: Alex Rivera <alex@cairn.dev>")
            }
            model.setCommitOption(\.signsOffCommits, true)
            if try await attempt("Hooked", { await model.requestCommit() }) || model.localChangesError == nil {
                return report(name, "the hook did not stop a normal commit")
            }
            model.setCommitOption(\.skipsCommitHooks, true)
            let plain = try await attempt("Plain") { await model.requestCommit() }
            let staged = try await attempt("Auto") { await model.commitFromShortcut(autoStage: true, push: false) }
            let pushed = try await attempt("Push") { await model.commitFromShortcut(autoStage: false, push: true) }
            let saved = RepoModel.loadUIState(from: model.uiStateStore, path: url.path)
            let kept = saved.signsOffCommits && saved.skipsCommitHooks
            report(name, plain && staged && pushed && kept ? nil : "\(plain) \(staged) \(pushed) \(kept) \(model.localChangesError ?? "")")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Local changes in the way: git refuses, the stash stays, and the error reaches the sheet.
    static func checkBranchFromStash() async {
        let name = "a refused branch from a stash keeps the stash"
        do {
            let (model, url) = try await probe("stash-branch")
            defer { model.closeRepository() }
            try write("stashed\n", to: "a.txt", in: url)
            try await StashCommand.push(message: "Work", includeUntracked: true, onlyStaged: false, afterMode: .discard, in: url)
            try write("two\n", to: "a.txt", in: url)
            _ = try await Git.run(["commit", "-am", "Second"], in: url)
            try write("in the way\n", to: "a.txt", in: url)
            await model.reload()
            guard let stash = model.stashes.first else { return report(name, "no stash") }
            var message: String?
            do { try await model.createBranch(named: "rescue", from: stash) } catch { message = "\(error)" }
            let kept = model.stashes.first?.id == stash.id && model.currentBranch?.name == "main"
            _ = try await Git.run(["checkout", "--", "a.txt"], in: url)
            try await model.createBranch(named: "rescue", from: stash)
            let moved = model.stashes.isEmpty && model.currentBranch?.name == "rescue" && model.unstaged.map(\.path) == ["a.txt"]
            report(name, kept && moved && message?.contains("a.txt") == true ? nil : "\(kept) \(moved) \(message ?? "no error")")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Commits pointer files as they are, so it works without git-lfs.
    static func prepareLFSRepo() async throws -> URL {
        let (model, url) = try await probe("lfs")
        model.closeRepository()
        func pointer(_ digit: Character, _ size: Int) -> String {
            "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "4d7a21\(digit)", count: 9))\(digit)\nsize \(size)\n"
        }
        for (text, message) in [(pointer("a", 1_482_113), "Add intro video"), (pointer("b", 2_910_447), "Re-export intro video")] {
            try write(text, to: "intro.mov", in: url)
            _ = try await Git.run(["add", "-A"], in: url)
            _ = try await Git.run(["commit", "-m", message], in: url)
        }
        return url
    }

    /// Every kind of change, in nested folders with long names: in the last commit, and again as local changes.
    static func prepareChangesRepo() async throws -> URL {
        let (model, url) = try await probe("changes")
        model.closeRepository()
        func queue(_ limit: Int, _ extra: String = "") -> String {
            let steps = (1...18).map { "    func step\($0)() { run(\($0), limit: \($0 == 14 ? limit * 2 : 4)) }" }.joined(separator: "\n")
            return "import Foundation\n\n/// Exports one file at a time.\nstruct ExportQueue {\n    let limit = \(limit)\n\(extra)\n\(steps)\n}\n"
        }
        let views = ["ExportSheet", "ExportProgressViewWithCancelAndRetry", "ExportHistoryList", "ExportOptions"]
        for folder in ["Sources/App/Export/Views", "Sources/Core/Queue", "Tests/ExportTests", "Assets"] {
            try FileManager.default.createDirectory(at: url.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        func commit(_ message: String) async throws {
            _ = try await Git.run(["add", "-A"], in: url)
            _ = try await Git.run(["commit", "-m", message], in: url)
        }
        for view in views { try write("struct \(view) {}\n", to: "Sources/App/Export/Views/\(view).swift", in: url) }
        try write(queue(2), to: "Sources/Core/Queue/ExportQueue.swift", in: url)
        try write("old helper\n", to: "Sources/Core/Queue/LegacyQueue.swift", in: url)
        try Data([0, 1, 2, 3]).write(to: url.appendingPathComponent("Assets/sounds.bin"))
        try write("# Export\n", to: "README.md", in: url)
        try await commit("Add export")

        try write(queue(4, "    let retries = 3"), to: "Sources/Core/Queue/ExportQueue.swift", in: url)
        for view in views.dropLast() { try write("struct \(view) {\n    let title = \"\(view)\"\n}\n", to: "Sources/App/Export/Views/\(view).swift", in: url) }
        try FileManager.default.removeItem(at: url.appendingPathComponent("Sources/Core/Queue/LegacyQueue.swift"))
        try write("struct ExportQueueTests {}\n", to: "Tests/ExportTests/ExportQueueTests.swift", in: url)
        try Data((0..<4_096).map { UInt8($0 % 251) }).write(to: url.appendingPathComponent("Assets/sounds.bin"))
        try await commit("Retry failed exports and run four at a time")

        try write(queue(8, "    let retries = 5\n    let timeout = 30"), to: "Sources/Core/Queue/ExportQueue.swift", in: url)
        try write("# Export\n\nRuns eight exports at a time.\n", to: "README.md", in: url)
        _ = try await Git.run(["mv", "Sources/App/Export/Views/ExportOptions.swift", "Sources/App/Export/Views/ExportSettings.swift"], in: url)
        _ = try await Git.run(["add", "README.md"], in: url)
        for view in views.dropLast() { try write("struct \(view) {}\n", to: "Sources/App/Export/Views/\(view).swift", in: url) }
        try FileManager.default.removeItem(at: url.appendingPathComponent("Tests/ExportTests/ExportQueueTests.swift"))
        try write("- Check the sheet at 360 points\n", to: "NOTES.md", in: url)
        return url
    }

    /// 1,000 lines with a change every 40 lines.
    static func prepareLongFileRepo() async throws -> URL {
        let (model, url) = try await probe("long-file")
        model.closeRepository()
        var lines = (1...1000).map { "let row\($0) = \($0 * 7)" }
        try write(lines.joined(separator: "\n") + "\n", to: "Rows.swift", in: url)
        _ = try await Git.run(["add", "-A"], in: url)
        _ = try await Git.run(["commit", "-m", "Add rows"], in: url)
        for i in stride(from: 39, to: 1000, by: 40) { lines[i] = "let row\(i + 1) = 0 // reset" }
        try write(lines.joined(separator: "\n") + "\n", to: "Rows.swift", in: url)
        return url
    }

    /// The first change on screen stays at its height when more, fewer or all lines are shown.
    static func checkDiffPlace(model: RepoModel, name: String) async {
        func settle() async { try? await Task.sleep(for: .seconds(0.6)) }
        func place() -> (line: Int, height: Int)? {
            guard let viewport = DiffViewport.latest, let visible = viewport.visibleRows,
                  let row = visible.first(where: { viewport.rows.indices.contains($0) && viewport.rows[$0].isChange })
            else { return nil }
            return (max(viewport.rows[row].old, viewport.rows[row].new), row - visible.lowerBound)
        }
        for _ in 1...5 {
            model.requestStepHunk(delta: 1)
            await settle()
        }
        var seen = [place()]
        let steps: [() -> Void] = [
            { AppSettings.shared.value.showsAllDiffLines = false },
            { model.requestDiffLines(more: true) },
            { model.requestDiffLines(more: true) },
            { model.requestDiffLines(more: false) },
            { AppSettings.shared.value.showsAllDiffLines = true },
        ]
        for step in steps {
            step()
            await settle()
            // A busy Mac can draw later than that: up to 3 s more. A diff that lands wrong and stays there still fails.
            for wait in 0..<30 {
                if let start = seen[0], let now = place(), now.line == start.line, abs(now.height - start.height) <= 1 {
                    if wait > 0 { print("SELF \(name): in place \(wait * 100) ms late") }
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            seen.append(place())
        }
        let lines = Set(seen.map { $0?.line ?? 0 }), heights = seen.map { $0?.height ?? -99 }
        let ok = lines.count == 1 && lines.first! > 200 && heights.max()! - heights.min()! <= 1
        report("\(name) keeps its place", ok ? nil : "\(seen)")
    }

    /// Real clicks and keys on the commit list.
    static func checkCommitClicks(model: RepoModel, window: NSWindow) async {
        let name = "clicks and arrows select one or several commits"
        func scrollViews(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        let height = CGFloat(model.commits.count) * Layout.historyRowHeight
        guard model.commits.count > 5,
              let list = scrollViews(in: window.contentView).filter({ ($0.documentView?.bounds.height ?? 0) >= height - 1 })
                  .max(by: { $0.bounds.width < $1.bounds.width })?.documentView
        else { return report(name, "no commit list") }

        func click(_ row: Int, _ modifiers: NSEvent.ModifierFlags = [], times: Int = 1) async {
            let top = (CGFloat(row) + 0.5) * Layout.historyRowHeight
            let y = list.isFlipped ? top : list.bounds.maxY - top
            let location = list.convert(NSPoint(x: list.bounds.midX, y: y), to: nil)
            for count in 1...times {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: modifiers,
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: count, pressure: 1
                    ) else { continue }
                    NSApp.postEvent(event, atStart: false)
                }
            }
            try? await Task.sleep(for: .seconds(0.6))
        }
        func down(_ modifiers: NSEvent.ModifierFlags = []) async {
            let key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 125
            ) { window.sendEvent(event) }
            try? await Task.sleep(for: .seconds(0.4))
        }
        var seen: [String] = []
        func note() {
            let rows = model.commits.indices.filter { model.commitSelection.contains(model.commits[$0].id) }
            let lead = model.selectedCommit.flatMap { model.commitIndexByID[$0] } ?? -1
            seen.append("\(rows)\(lead)\(model.selectedBatch == nil ? "" : "+")\(model.activeSheet == nil ? "" : "!")")
        }
        await click(1); note()
        await click(3, .command); note()
        await click(5, .shift); note()
        await click(4, .command); note()
        await click(2); note()
        await down(); note()
        await down(.shift); note()
        await down(); note()
        await click(0, .command, times: 2); note()
        let wanted = ["[1]1", "[1, 3]3+", "[3, 4, 5]5+", "[3, 5]5+", "[2]2", "[3]3", "[3, 4]4+", "[5]5", "[5]5"]
        report(name, seen == wanted ? nil : "\(seen)")

        let other = model.commits.firstIndex { !$0.isCurrentHead && !$0.isMerged } ?? 1
        await click(other, times: 2)
        report("a double-click still checks out one commit", model.activeSheet == nil ? "no sheet for row \(other)" : nil)
        model.activeSheet = nil
        try? await Task.sleep(for: .seconds(0.6))
    }

    /// Three commits to squash on `main`, and three branches to merge into it.
    static func prepareSeveralRepo() async throws -> URL {
        let (model, url) = try await probe("several")
        model.closeRepository()
        for message in ["Add export command", "Write exported files atomically", "Show progress while exporting"] {
            _ = try await Git.run(["commit", "--allow-empty", "-m", message], in: url)
        }
        for (branch, message) in [("feature/sound", "Play a sound when done"), ("feature/share", "Share from the toolbar"), ("fix/typo", "Fix a typo in Settings")] {
            _ = try await Git.run(["checkout", "-q", "-b", branch, "main"], in: url)
            _ = try await Git.run(["commit", "--allow-empty", "-m", message], in: url)
        }
        _ = try await Git.run(["checkout", "-q", "main"], in: url)
        return url
    }

    static func checkSelectionAfterReload() async {
        let name = "a reload keeps the selected commits and drops those that are gone"
        do {
            let (model, url) = try await probe("commit-selection")
            defer { model.closeRepository() }
            for message in ["Second", "Third", "Fourth"] {
                _ = try await Git.run(["commit", "--allow-empty", "-m", message], in: url)
            }
            await model.reload()
            func subjects() -> [String] { model.selectedBatch?.commits.map(\.subject) ?? [] }
            for (i, commit) in model.commits.prefix(3).reversed().enumerated() { model.click(commit, i == 0 ? .only : .toggle) }
            _ = try await Git.run(["commit", "--allow-empty", "-m", "Fifth"], in: url)
            await model.reload()
            let kept = subjects()
            _ = try await Git.run(["reset", "--hard", "HEAD~2"], in: url)
            await model.reload()
            let left = subjects()
            let lead = model.commits.first { $0.id == model.selectedCommit }?.subject
            let ok = kept == ["Fourth", "Third", "Second"] && left == ["Third", "Second"] && lead == "Third"
            report(name, ok ? nil : "\(kept) \(left) \(lead ?? "none")")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Messages of failed and successful commits are kept, and using one can be undone.
    static func checkRecentMessages(model: RepoModel, window: NSWindow) async {
        // An event ends the undo group, as a click or a key does.
        func settle() async {
            if let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
            ) { NSApp.postEvent(event, atStart: false) }
            try? await Task.sleep(for: .seconds(0.4))
        }
        let name = "using a recent message can be undone"
        guard let editor = CommitEditorLocator.textView(in: window.contentView) else { return report(name, "no editor") }
        model.commitMessage = ""
        await settle()
        window.makeFirstResponder(editor)
        editor.insertText("Typed first", replacementRange: editor.selectedRange())
        await settle()
        let replaced = CommitEditorLocator.replaceText(in: window, with: "Recent\n\nBody")
        await settle()
        let used = model.commitMessage
        editor.insertText("!", replacementRange: editor.selectedRange())
        await settle()
        var steps: [String] = []
        for _ in 1...2 {
            editor.undoManager?.undo()
            await settle()
            steps.append(model.commitMessage)
        }
        let ok = replaced && used == "Recent\n\nBody" && steps == ["Recent\n\nBody", "Typed first"]
        report(name, ok ? nil : "\(replaced) \(used) \(steps)")
        model.commitMessage = ""
    }

    // MARK: - Hosting accounts

    static func clearAccounts() {
        let model = HostingAccountsModel.shared
        try? FileManager.default.removeItem(at: model.store.fileURL)
        model.refresh()
    }

    static func day(_ days: Int) -> String {
        HostingAccount.day(of: Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now)
    }

    private static func seedAccounts() {
        clearAccounts()
        let model = HostingAccountsModel.shared
        try? model.add(provider: .azureDevOps, host: "", organization: "Contoso", username: "alex@cairn.dev", token: "test-token", expires: day(5),
                       commitName: "Alex Rivera", commitEmail: "alex@contoso.example")
        try? model.add(provider: .github, host: "", organization: "", username: "alex", token: "test-token")
    }

    /// With the list open: a new token in Settings, and coming back to Cairn after a change on the host's page.
    static func checkCloneListFollowsToken() async {
        let model = HostingAccountsModel.shared
        guard let send = CloneRepositoryList.testSend, let account = model.accounts.last else { return }
        let seen = Mutex<[String]>([])
        CloneRepositoryList.testSend = { request in
            seen.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization") ?? "") }
            return try await send(request)
        }
        try? model.update(account, provider: .github, host: "", organization: "", username: "alex", newToken: "new-token")
        try? await Task.sleep(for: .seconds(1))
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try? await Task.sleep(for: .seconds(1))
        let tokens = seen.withLock { $0 }
        report("the repository list follows a changed token", tokens == ["Bearer new-token", "Bearer new-token"] ? nil : "\(tokens)")
        CloneRepositoryList.testSend = send
    }

    static func clearCloneList() {
        CloneSheet.testAccount = nil
        CloneRepositoryList.testSend = nil
        CloneRepositoryList.testFilter = ""
        clearAccounts()
    }

    /// The Clone sheet on an account, with saved answers instead of a host.
    static func prepareCloneList(_ page: String) {
        seedAccounts()
        if page == "clone-sheet-azure" {
            // A name wider than the sheet: the layout check fails when the pop-up does not give way.
            try? HostingAccountsModel.shared.add(
                provider: .azureDevOps, host: "", organization: "Fabrikam-International-Engineering-Services", username: "alexandra.rivera@fabrikam.example", token: "test-token"
            )
        }
        let accounts = HostingAccountsModel.shared.accounts
        CloneSheet.testAccount = (page == "clone-sheet-azure" ? accounts.first : accounts.last)?.id
        CloneRepositoryList.testFilter = page == "clone-sheet-no-match" ? "nothing" : ""
        let status = page == "clone-sheet-rejected" ? 401 : 200
        let gitHub = [("alex", "dotfiles"), ("contoso", "app"), ("alex", "notes"), ("contoso", "website"), ("contoso", "design-system"), ("fabrikam", "tools")].map {
            #"{"name": "\#($1)", "owner": {"login": "\#($0)"}, "clone_url": "https://github.com/\#($0)/\#($1).git", "ssh_url": "git@github.com:\#($0)/\#($1).git", "private": \#($0 == "contoso")}"#
        }.joined(separator: ",")
        let azure = [("Web Shop", "Storefront"), ("Web Shop", "Payment Service"), ("Backend", "api"), ("Backend", "jobs")].map {
            #"{"name": "\#($1)", "project": {"name": "\#($0)"}, "remoteUrl": "https://dev.azure.com/Contoso/\#($0)/_git/\#($1)"}"#
        }.joined(separator: ",")
        CloneRepositoryList.testSend = switch page {
        case "clone-sheet-offline": nil
        case "clone-sheet-loading": { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() }
        default: { request in
            let isAzure = request.url?.host() == "dev.azure.com"
            guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badURL)
            }
            return (Data((isAzure ? "{\"value\": [\(azure)]}" : "[\(gitHub)]").utf8), response)
        }
        }
    }

    /// Settings > Git with an account sheet, with tokens macOS asks about, and with a file that cannot be read.
    static let accountStates: [(String, @MainActor () -> Void)] = [
        ("account-sheet", {
            seedAccounts()
            HostingAccountsModel.shared.editor = AccountEditor(existing: HostingAccountsModel.shared.accounts.first)
        }),
        ("account-sheet-github", {
            clearAccounts()
            HostingAccountsModel.shared.editor = AccountEditor(
                existing: nil, draft: HostingAccount(provider: .github, organization: "contoso")
            )
        }),
        ("account-sheet-permissions", {
            clearAccounts()
            AccountEditorSheet.testReport = .init(
                message: "GitHub accepts this token, but it lacks Pull requests (Read and write).",
                grants: ["Contents (Read and write)": .readable, "Pull requests (Read and write)": .missing, "Commit statuses (Read)": .enabled]
            )
            HostingAccountsModel.shared.editor = AccountEditor(existing: nil, draft: HostingAccount(provider: .github, organization: "contoso"))
        }),
        ("accounts-expiring", {
            AccountEditorSheet.testReport = nil
            seedAccounts()
            let model = HostingAccountsModel.shared
            try? model.add(provider: .gitlab, host: "", organization: "", username: "alex", token: "test-token", expires: day(-2))
            try? model.add(provider: .codeberg, host: "", organization: "", username: "alex", token: "test-token", expires: HostingAccount.neverExpires)
        }),
        ("accounts-locked", {
            seedAccounts()
            HostingAccountsModel.testTokens?.lockItems()
            HostingAccountsModel.shared.refresh()
        }),
        ("accounts-unreadable", {
            try? Data("broken".utf8).write(to: HostingAccountsModel.shared.store.fileURL)
            HostingAccountsModel.shared.refresh()
        }),
    ]

    /// The Account menu of a repository's settings: found, chosen, several matches, and none on the second host.
    static func accountPages(launcher: LauncherModel) async -> [(String, RepositorySettingsModel)] {
        clearAccounts()
        let accounts = HostingAccountsModel.shared
        try? accounts.add(provider: .github, host: "", organization: "Contoso", username: "alex", token: "test-token")
        try? accounts.add(provider: .gitlab, host: "", organization: "", username: "alex", token: "test-token")
        try? accounts.add(provider: .gitlab, host: "", organization: "", username: "work", token: "test-token")
        var pages: [(String, RepositorySettingsModel)] = []
        for (name, urls) in [
            ("automatic", ["https://github.com/contoso/app.git"]), ("chosen", ["git@github.com:contoso/app.git"]),
            ("several", ["https://gitlab.com/acme/app.git", "https://codeberg.org/acme/app.git"]),
        ] {
            guard let (tab, url) = try? await probe("account-\(name)") else { continue }
            tab.closeRepository()
            for (index, address) in urls.enumerated() { _ = try? await Git.run(["remote", "add", "remote\(index)", address], in: url) }
            if name == "chosen" { try? await AccountChoice.save(.savedCredentials, host: "github.com", in: url) }
            let page = RepositorySettingsModel(url: url, launcher: launcher)
            await page.load()
            pages.append((name, page))
        }
        // A choice survives a new model, as after a restart.
        if let page = pages.first?.1, let id = accounts.accounts.first?.id {
            page.setAccount(.account(id), host: "github.com")
            await page.load()
            let again = RepositorySettingsModel(url: page.url, launcher: launcher)
            await again.load()
            report("the account of a repository is kept", again.accountChoices == ["github.com": .account(id)] ? nil : "\(again.accountChoices)")
            page.setAccount(nil, host: "github.com")
            await page.load()
            report("Automatic removes the choice", page.accountChoices.isEmpty ? nil : "\(page.accountChoices)")
        }
        return pages
    }

    static func checkAccounts() async {
        let model = HostingAccountsModel.shared
        seedAccounts()
        defer { clearAccounts() }
        guard let account = model.accounts.last, model.accounts.count == 2 else {
            report("hosting accounts", "not added")
            return
        }
        func edit(host: String, token: String?) -> Bool {
            (try? model.update(account, provider: .github, host: host, organization: "", username: "alex", newToken: token)) != nil
        }
        let refused = !edit(host: "github.example.com", token: nil) && model.accounts.last?.host == "github.com"
        let changed = edit(host: "github.example.com", token: "new-token") && model.tokenStatus[account.id] == .saved
        report("a new host asks for the token again", refused && changed ? nil : "\(refused) \(changed)")

        if let soon = model.accounts.first {
            let tomorrow = Date.now.addingTimeInterval(86_400)
            let warnings = [model.shouldWarnExpiry(of: soon), model.shouldWarnExpiry(of: soon), model.shouldWarnExpiry(of: soon, now: tomorrow)]
            report("a token that expires soon warns once a day", warnings == [true, false, true] ? nil : "\(warnings)")
        }

        HostingAccountsModel.testTokens?.lockItems()
        model.refresh()
        let asked = model.needsKeychainAccess
        try? await model.allowKeychainAccess()
        report("locked tokens wait for Allow Access", asked && !model.needsKeychainAccess ? nil : "\(asked)")

        try? model.delete(account)
        report("a removed account stays removed", (try? model.store.loadAccounts().count) == 1 ? nil : "\(model.accounts.count)")
    }

    /// The commit box and the commit itself, before and after the account gets a name and email.
    static func checkCommitIdentity() async {
        let name = "a commit is from the account of the repository"
        let accounts = HostingAccountsModel.shared
        seedAccounts()
        defer { clearAccounts() }
        do {
            let (model, url) = try await probe("commit-identity")
            defer { model.closeRepository() }
            for key in ["user.name", "user.email"] { try await GitConfig.set(key, "", scope: .local, in: url) }
            _ = try await Git.run(["remote", "add", "origin", "git@github.com:contoso/app.git"], in: url)
            guard let account = accounts.accounts.last else { return report(name, "no account") }
            try accounts.update(account, provider: .github, host: "", organization: "", username: "alex", newToken: nil,
                                commitName: "Alex at Work", commitEmail: "alex@contoso.example")
            await model.loadCommitIdentity()
            let shown = model.commitIdentity?.email.value
            model.commitMessage = "Second"
            try write("two\n", to: "a.txt", in: url)
            await model.loadLocalChanges()
            await model.stageAll()
            await model.requestCommit()
            let made = try await Git.run(["log", "-1", "--format=%s %an %ae"], in: url)
            report(name, shown == "alex@contoso.example" && made == "Second Alex at Work alex@contoso.example\n" ? nil : "\(shown ?? "") \(made)")
        } catch {
            report(name, "\(error)")
        }
    }

    static func checkMessagesAreKept() async {
        let name = "a message is kept when the commit fails"
        do {
            let (model, url) = try await probe("recent-messages")
            defer { model.closeRepository() }
            let hook = url.appendingPathComponent(".git/hooks/pre-commit")
            try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
            try write("two\n", to: "a.txt", in: url)
            await model.loadLocalChanges()
            await model.stageAll()
            model.commitMessage = "Stopped by a hook"
            await model.requestCommit()
            let failed = model.localChangesError != nil
            let saved = RepoModel.loadUIState(from: model.uiStateStore, path: url.path).recentCommitMessages
            report(name, failed && saved == ["Stopped by a hook"] ? nil : "\(failed) \(saved)")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Hundreds of refs on the first commit, and a detached commit no ref contains.
    static func prepareContainedRepo() async throws -> (url: URL, lost: String) {
        let (model, url) = try await probe("contained")
        model.closeRepository()
        _ = try await Git.run(["commit", "--allow-empty", "-m", "Second"], in: url)
        for i in 1...300 {
            _ = try await Git.run(["update-ref", String(format: "refs/tags/v1.%03d", i), "HEAD"], in: url)
        }
        for name in ["heads/feature/a-branch-name-long-enough-to-be-cut-in-the-middle", "remotes/origin/main", "remotes/origin/release/1.0"] {
            _ = try await Git.run(["update-ref", "refs/\(name)", "HEAD"], in: url)
        }
        _ = try await Git.run(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"], in: url)
        _ = try await Git.run(["checkout", "-q", "--detach"], in: url)
        _ = try await Git.run(["commit", "--allow-empty", "-m", "On no branch"], in: url)
        return (url, try await Git.run(["rev-parse", "HEAD"], in: url).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A push of a new branch offers a pull request, a second push does not, and the branch menus name it as the host does.
    static func checkPullRequestOffer() async {
        let name = "a push that creates a branch offers a pull request"
        do {
            let (model, url) = try await probe("pull-request")
            defer { model.closeRepository() }
            let server = url.appendingPathComponent(".git/cairn-test/server.git")
            _ = try await Git.run(["init", "--bare", "--initial-branch=main", server.path], in: url)
            // The address is GitLab's, the push goes to the folder.
            _ = try await Git.run(["remote", "add", "origin", "https://gitlab.com/contoso/app.git"], in: url)
            _ = try await Git.run(["remote", "set-url", "--push", "origin", server.path], in: url)
            _ = try await Git.run(["branch", "feature/login"], in: url)
            func push(_ branch: String) async throws -> Bool {
                let isNew = try await PushCommand.push(localBranch: branch, remote: "origin", remoteBranch: branch, setUpstream: true, in: url)
                await model.reload()
                if isNew { await model.offerPullRequest(for: branch, on: "origin") }
                return isNew
            }
            let first = try await push("main"), quiet = model.toasts.isEmpty
            let second = try await push("feature/login"), again = try await push("feature/login")
            let page = "https://gitlab.com/contoso/app/-/merge_requests/new?merge_request%5Bsource_branch%5D=feature/login&merge_request%5Btarget_branch%5D=main"
            let offered = model.toasts.map(\.action) == [.createPullRequest(URL(string: page)!, noun: "Merge Request")]
            let title = model.branches.first { $0.name == "feature/login" }.flatMap(model.createPullRequestTitle)
            let ok = first && quiet && second && !again && offered && title == "Create Merge Request…"
            report(name, ok ? nil : "\(first) \(quiet) \(second) \(again) \(model.toasts.map(\.action)) \(title ?? "no title")")
        } catch {
            report(name, "\(error)")
        }
    }

    static func checkContainingRefs(model: RepoModel) async {
        let name = "containing refs run when asked and never show for another commit"
        func lookups() -> Int { CommandLog.shared.entries().filter { $0.args.contains("--contains") }.count }
        func tags() -> Int? {
            guard case .success(let refs)? = model.containingRefs?.result else { return nil }
            return refs.tags.count
        }
        guard let lost = model.commits.first, let first = model.commits.last else { return report(name, "no commits") }
        model.showsContainingRefs = false
        try? await Task.sleep(for: .seconds(0.5))
        let before = lookups()
        for commit in [first, lost, first] {
            model.selectedCommit = commit.id
            await model.loadFilesIfNeeded()
            try? await Task.sleep(for: .seconds(0.4))
        }
        let idle = lookups() == before

        model.containingRefs = nil
        let slow = Task { await model.findContainingRefs(of: first.id) }
        while model.containingRefs?.sha != first.id || model.containingRefs?.result != nil { await Task.yield() }
        await model.findContainingRefs(of: lost.id)
        await slow.value
        let last = model.containingRefs?.sha == lost.id && tags() == 0
        await model.findContainingRefs(of: first.id)
        let ok = idle && last && tags() == 300
        report(name, ok ? nil : "idle \(idle) last \(last) tags \(tags() ?? -1)")
    }
}
