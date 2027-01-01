import AppKit
import GitCore
import IOKit.pwr_mgt
import SwiftUI

/// Screenshot mode for agents.
///   APP_STORE=/tmp/test.json APP_SEED=1 APP_SNAPSHOT=/tmp/shots ~/Applications/Cairn.app/Contents/MacOS/Cairn
/// Writes <page>-light.png and <page>-dark.png plus <page>-<mode>-layout.json, then quits.
/// APP_SNAPSHOT_PAGES=welcome,working-copy,settings limits the pages.
/// Add APP_ACCENT=<id> to compare accent colors.
@MainActor
enum Snapshot {
    private static var started = false
    private static weak var launcherForSnapshot: LauncherModel?
    /// File History opens with its two newest versions selected, to show the comparison.
    static var fileHistoryComparesTwo = false

    private static let allPages: [String] = [
        "welcome",
        "first-launch",
        "tabs",
        "submodules",
        "add-worktree-sheet",
        "clone-sheet",
        "clone-sheet-github",
        "clone-sheet-azure",
        "clone-sheet-no-match",
        "clone-sheet-loading",
        "clone-sheet-rejected",
        "clone-sheet-offline",
        "init-sheet",
        "trust-repo-sheet",
        "command-palette-sheet",
        "command-palette-blame",
        "blame-sheet",
        "file-history-sheet",
        "file-history-compare",
        "compare-sheet",
        "command-log-sheet",
        "revision-files",
        "image-diff",
        "image-diff-swipe",
        "image-diff-blend",
        "diff-lfs",
        "real-repo",
        "history",
        "history-several",
        "merge-commits-sheet",
        "squash-sheet",
        "history-filtered",
        "history-focus",
        "history-search",
        "history-search-author",
        "history-search-path",
        "commit-changes",
        "commit-changes-binary",
        "commit-detail",
        "commit-detail-merge",
        "commit-detail-signed",
        "commit-contained-popover",
        "history-many-refs",
        "history-all-refs-popover",
        "commit-contained-none-popover",
        "commit-contained-loading-popover",
        "working-copy",
        "working-copy-many",
        "working-copy-several",
        "working-copy-clean",
        "working-copy-amend",
        "working-copy-options",
        "working-copy-recent",
        "working-copy-conflict",
        "working-copy-conflict-deleted",
        "conflict-editor-sheet",
        "conflict-editor-resolved-sheet",
        "conflict-editor-lines-sheet",
        "conflict-editor-changed-sheet",
        "working-copy-stash-conflict",
        "working-copy-stash-resolved",
        "conflict-editor-stash-sheet",
        "stashes",
        "stash-branch-sheet",
        "diff-side-by-side",
        "diff-all-lines",
        "diff-all-lines-side-by-side",
        "diff-context-popover",
        "discard-sheet",
        "recover-sheet",
        "recover-empty",
        "checkout-sheet",
        "checkout-overwrite-sheet",
        "remote-pruning",
        "checkout-error-toast",
        "push-new-branch-toast",
        "branch-sidebar",
        "pr-sidebar-empty",
        "pr-sidebar-no-account",
        "pr-sidebar-rate-limited",
        "pr-conversation",
        "pr-conversation-draft",
        "pr-conversation-merged",
        "pr-checks-failing",
        "pr-edit-sheet",
        "pr-commits",
        "pr-files",
        "pr-files-outdated",
        "pr-files-thread",
        "pr-files-new-comment",
        "pr-files-suggestion",
        "pr-files-outdated-thread",
        "pr-review-popover",
        "pr-review-own-popover",
        "pr-merge-sheet",
        "pr-merge-blocked",
        "pr-merge-conflicts",
        "pr-merge-auto",
        "pr-azure-conversation",
        "pr-azure-merge-sheet",
        "pr-checkout-sheet",
        "pr-checkout-worktree",
        "pr-create-sheet",
        "pr-create-not-pushed",
        "pr-create-no-account",
        "pr-create-reviewers-popover",
        "create-branch-sheet",
        "delete-branch-sheet",
        "create-tag-sheet",
        "merge-sheet",
        "add-remote-sheet",
        "edit-remote-sheet",
        "set-upstream-sheet",
        "stash-sheet",
        "cherry-pick-sheet",
        "reset-sheet",
        "rebase-sheet",
        "interactive-rebase-sheet",
        "fetch-sheet",
        "pull-sheet",
        "push-sheet",
        "push-sheet-rejected",
        "add-to-ignore-sheet",
        "apply-sheet",
        "lfs-locks-sheet",
        "gitflow-sheet",
        "custom-action-sheet",
        "statistics",
        "statistics-author",
        "bisect-banner",
        "conventional-commit-sheet",
        "reflog-sheet",
        "workspaces-sheet",
        "new-tab-sheet",
    ]

    static func runIfRequested(launcher: LauncherModel, openSettings: OpenSettingsAction) {
        guard !started else { return }
        let model = launcher.active
        launcherForSnapshot = launcher
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["APP_SNAPSHOT"], !dir.isEmpty else { return }
        started = true

        guard RepoModel.isStoreOverridden else {
            print("SNAPSHOT refused: set APP_STORE to a file in /tmp")
            NSApp.terminate(nil)
            return
        }

        let only = env["APP_SNAPSHOT_PAGES"].map { Set($0.split(separator: ",").map(String.init)) }
        for page in (only ?? []).subtracting(allPages + ["settings"]) { print("SNAPSHOT unknown page \(page)") }

        Task {
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Snapshots" as CFString, kIOPMUserActiveLocal, &activity)
            var awake: IOPMAssertionID = 0
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Snapshots" as CFString,
                &awake
            )

            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

            let seedRepoURL = await SeedData.prepareIfRequested()
            model.recentRepositories = RecentRepositoryStore(
                fileURL: URL(fileURLWithPath: env["APP_STORE"]!)
            ).load()

            try? await Task.sleep(for: .seconds(1.2))
            // The welcome page sizes the window to its dialog itself.
            if model.url != nil, let main = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !$0.isSheet }) {
                main.setContentSize(NSSize(width: Layout.windowDefaultWidth, height: Layout.windowDefaultHeight))
                main.center()
            }

            checkHotkeys()
            checkShortcutTable()

            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)

                for page in allPages where only?.contains(page) ?? true {
                    // "real-repo" runs only with APP_SNAPSHOT_REPO=<path>, e.g. a large clone for timing.
                    if page == "real-repo" && env["APP_SNAPSHOT_REPO"] == nil { continue }
                    if page == "tabs" {
                        await prepareTabs(launcher: launcher, seedRepoURL: seedRepoURL)
                    } else {
                        await prepare(page: page, model: model, seedRepoURL: seedRepoURL)
                    }
                    try? await Task.sleep(for: .seconds(0.9))
                    let main = NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !$0.isSheet }
                    let shown = NSApp.windows.filter { $0.isVisible && ["main", "welcome"].contains($0.identifier?.rawValue) }
                    if shown.count != 1 {
                        print("SELF one of main and welcome window shown (\(page)): FAIL \(NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") vis=\($0.isVisible)" })")
                    }
                    // The first sheet of a run can take longer to open; without it the page's checks would be skipped.
                    for _ in 0..<20 where page.hasSuffix("-sheet") && main?.attachedSheet == nil {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    let targetWindow: NSWindow? = page.hasSuffix("-sheet") ? (main?.attachedSheet ?? main) : main
                    let popover = page.hasSuffix("-popover") ? NSApp.windows.first { $0.isVisible && ($0.parent === main || $0.parent === main?.attachedSheet) && !$0.isSheet } : nil
                    await capture(to: "\(dir)/\(page)-\(mode).png", window: popover ?? targetWindow)
                    if page == "branch-sidebar", mode == "dark", let main { await SnapshotChecks.checkPullRequests(model: model, window: main) }
                    if page == "pr-conversation", mode == "dark", let main { await SnapshotChecks.checkPullRequestPage(model: model, window: main) }
                    if page == "pr-create-not-pushed", mode == "dark" { await SnapshotChecks.checkCreate(model: model) }
                    if page == "pr-checkout-sheet", mode == "dark" { await SnapshotChecks.checkCheckout(model: model) }
                    if page == "pr-merge-sheet", mode == "dark" { await SnapshotChecks.checkMerge(model: model) }
                    if page == "pr-review-popover", mode == "dark" { await SnapshotChecks.checkReview(model: model) }
                    if page == "pr-files-new-comment", mode == "dark", let main { await SnapshotChecks.checkLineComments(model: model, window: main) }
                    if page == "pr-files", mode == "dark", let main { await SnapshotChecks.checkPullRequestFiles(model: model, window: main) }
                    if page == "working-copy", mode == "dark" { SnapshotChecks.checkPaneIsDark("\(dir)/\(page)-\(mode).png") }
                    if page.hasPrefix("diff-all-lines") { await SnapshotChecks.checkDiffPlace(model: model, name: page) }
                    if page == "conflict-editor-sheet", let sheet = main?.attachedSheet { await checkConflictEditor(model: model, sheet: sheet) }
                    // Dark: on the first pass of a run the main window may not be found yet.
                    if page == "working-copy-stash-conflict", mode == "dark", let main {
                        await checkStashConflictUI(model: model, window: main)
                    }
                    if page == "history-search-path", let main { await checkSearchSuggestions(model: model, window: main) }
                    if page == "conflict-editor-lines-sheet", let sheet = main?.attachedSheet { await checkConflictLines(sheet: sheet) }
                    if page == "working-copy-recent", let main {
                        model.showConfirmClearMessages = true
                        try? await Task.sleep(for: .seconds(0.7))
                        let asked = main.attachedSheet != nil && model.uiState.recentCommitMessages.count == 3
                        SnapshotChecks.report("clearing recent messages asks first", asked ? nil : "not asked")
                        model.showConfirmClearMessages = false
                        try? await Task.sleep(for: .seconds(0.5))
                        await SnapshotChecks.checkRecentMessages(model: model, window: main)
                        await SnapshotChecks.checkMessagesAreKept()
                        model.clearRecentCommitMessages()
                    }
                    dismissSheets(model: model)
                    if page == "tabs" { resetTabs(launcher: launcher, keeping: model) }
                    // The welcome page has its own window; the next page's checks need the main one ready.
                    if model.url == nil, let seedRepoURL {
                        model.openRepository(seedRepoURL)
                        for _ in 0..<30 where !(launcher.mainWindow?.isKeyWindow == true && model.url != nil) {
                            try? await Task.sleep(for: .milliseconds(100))
                        }
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                    if page == "working-copy-amend" { await model.setAmend(false) }
                    if page == "working-copy-options" {
                        await model.setAmend(false)
                        model.setCommitOption(\.signsOffCommits, false)
                        model.setCommitOption(\.skipsCommitHooks, false)
                        await SnapshotChecks.checkCommitOptions()
                    }
                    if page == "stashes", mode == "dark", let main { await SnapshotChecks.checkFastActions(model: model, window: main) }
                    if page == "stash-branch-sheet" { await SnapshotChecks.checkBranchFromStash() }
                    if page == "history-several", let main {
                        await SnapshotChecks.checkCommitClicks(model: model, window: main)
                        await SnapshotChecks.checkSelectionAfterReload()
                    }
                    if page == "commit-contained-popover" { await SnapshotChecks.checkContainingRefs(model: model) }
                    if page == "history-focus" { await checkFiltersFollowCheckout(model: model) }
                    if page == "init-sheet" { await checkInit() }
                    if page == "submodules" { await checkOpenSubmodule(model: model) }
                    if page == "revision-files", let main { await checkRevisionTree(model: model, window: main) }
                    if page == "command-log-sheet" { checkCommandLog(model: model) }
                    if page == "blame-sheet", let target = model.commits.last {
                        // Blame prints abbreviated SHAs; clicking one must select the full commit in History.
                        model.sidebarSelection = .stashes
                        model.selectCommit(sha: String(target.id.prefix(7)))
                        model.sidebarSelection = .allBranches
                        print("SELF blame commit click selects it in history: \(model.selectedCommit == target.id ? "PASS" : "FAIL")")
                    }
                    try? await Task.sleep(for: .seconds(0.25))
                }
            }

            if only == nil || only?.contains("settings") == true {
                checkSettingsSearch(launcher: launcher)
                await checkGitIdentity()
                await SnapshotChecks.checkAccounts()
                await SnapshotChecks.checkCommitIdentity()
                await SnapshotChecks.checkAccountSignIn()
                await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
                await checkRepositorySettings(launcher: launcher, model: model)
                let main = launcher.mainWindow
                openSettings()
                try? await Task.sleep(for: .seconds(0.9))
                let settingsWindow = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                print("SELF settings window resizes: \(settingsWindow?.styleMask.contains(.resizable) == true ? "PASS" : "FAIL")")
                if let settingsWindow { await checkSettingsSidebarStill(settingsWindow, launcher: launcher) }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for tab in SettingsTab.allCases {
                        launcher.showSettings(tab)
                        try? await Task.sleep(for: .seconds(0.7))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-\(tab.rawValue)-\(mode).png", window: settings)
                    }
                    for (name, prepare) in SnapshotChecks.accountStates {
                        launcher.showSettings(.git)
                        prepare()
                        try? await Task.sleep(for: .seconds(0.9))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-\(name)-\(mode).png", window: settings?.attachedSheet ?? settings)
                        HostingAccountsModel.shared.editor = nil
                        try? await Task.sleep(for: .seconds(0.5))
                    }
                    for (name, page) in await SnapshotChecks.accountPages(launcher: launcher) {
                        launcher.showSettings(.repositories, path: [.repository(page)])
                        try? await Task.sleep(for: .seconds(0.9))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-repositories-account-\(name)-\(mode).png", window: settings)
                    }
                    SnapshotChecks.clearAccounts()
                    for (query, row) in [("tool", SettingsRow.setting(.commandLineTool)), ("fetch", .setting(.pruneOnFetch)), ("theme", .setting(.theme)), ("picture", .setting(.avatars)), ("proxy", .setting(.httpProxy)), ("skip", .setting(.skipFetchSheet)), ("recover", .setting(.recoveryDays)), ("push", .setting(.shortcut(.push))), ("zzz", nil)] {
                        launcher.settingsSearch.query = query
                        try? await Task.sleep(for: .seconds(0.3))
                        if let row { launcher.selectSettingsRow(row) }
                        try? await Task.sleep(for: .seconds(0.9))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-search-\(query)-\(mode).png", window: settings)
                        if case .setting(let item) = row, item.page == .repositories, launcher.settingsPath.count != 1 {
                            print("SELF settings search opens \(item): FAIL")
                        }
                    }
                    for query in ["stash", "zzz"] {
                        launcher.showSettings(.keyboardShortcuts)
                        launcher.settingsSearch.shortcutQuery = query
                        try? await Task.sleep(for: .seconds(0.7))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-shortcuts-\(query)-\(mode).png", window: settings)
                    }
                    launcher.selectSettingsRow(.setting(.httpProxy))
                    launcher.settingsSearch.query = ""
                    try? await Task.sleep(for: .seconds(0.5))
                    print("SELF settings search keeps the repository page: \(launcher.settingsPath.count == 1 ? "PASS" : "FAIL")")
                    launcher.settingsSearch.clear()
                    guard let seedRepoURL else { continue }
                    let repository = RepositorySettingsModel(url: seedRepoURL, launcher: launcher)
                    await repository.load()
                    repository.setSavedFetch(repository.defaultFetch)
                    if repository.templates.isEmpty {
                        repository.setTemplates([CommitTemplate(name: "Branch prefix", content: "${branch_name}: ")])
                    }
                    let pages: [(String, [SettingsRoute])] = [
                        ("repository", [.repository(repository)]),
                        ("issue-trackers", [.repository(repository), .issueTrackers(repository)]),
                        ("templates", [.repository(repository), .templates(repository)]),
                    ]
                    for (name, path) in pages {
                        launcher.showSettings(.repositories)
                        launcher.settingsPath = path
                        try? await Task.sleep(for: .seconds(0.9))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        await capture(to: "\(dir)/settings-repositories-\(name)-\(mode).png", window: settings)
                    }
                }
            }

            print("SNAPSHOT done \(dir)")
            for window in NSApp.windows {
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
            }
            NSApp.terminate(nil)
        }
    }

    /// Every hotkey on the C# Hotkeys page (macOS column) must be a main-menu key equivalent.
    /// Not yet ported: ⌘⌥P workspaces, ⌘-/= zoom, ⌘J detail panel.
    private static func checkHotkeys() {
        let f5 = String(UnicodeScalar(NSF5FunctionKey)!)
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let terminal = KeyLayout.resolve("`")
        let expected: [(String, NSEvent.ModifierFlags)] = [
            (",", .command), ("t", .command), ("w", .command), (left, [.command, .option]), (right, [.command, .option]),
            ("l", .command), ("p", .command), ("q", .command), ("r", .command),
            ("1", .command), ("2", .command), ("3", .command), ("f", [.command, .shift]),
            ("\r", [.command, .shift]), ("\r", [.command, .option]), ("b", .command),
            (down, .command), (down, [.command, .shift]), (up, [.command, .shift]), ("p", [.command, .shift]),
            ("e", .command), (down, .option), (up, .option), (f5, []), (String(terminal.0), terminal.1.contains(.option) ? [.control, .option] : .control),
        ]
        var found: [(String, NSEvent.ModifierFlags)] = []
        func walk(_ menu: NSMenu?) {
            for item in menu?.items ?? [] {
                if !item.keyEquivalent.isEmpty {
                    found.append((item.keyEquivalent.lowercased(), item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])))
                }
                walk(item.submenu)
            }
        }
        walk(NSApp.mainMenu)
        let missing = expected.filter { key, mods in !found.contains { $0.0 == key && $0.1 == mods } }
        print("SELF C# hotkeys in menus: \(missing.isEmpty ? "PASS" : "FAIL missing \(missing.map { "\($0.1.rawValue)+\($0.0.unicodeScalars.map { String($0.value, radix: 16) })" })")")
    }

    /// The shortcut table has no clash, and each menu entry in it is a key equivalent of the main menu.
    private static func checkShortcutTable() {
        let flags: [(EventModifiers, NSEvent.ModifierFlags)] = [(.command, .command), (.shift, .shift), (.option, .option), (.control, .control)]
        func mask(_ s: Shortcut) -> NSEvent.ModifierFlags { NSEvent.ModifierFlags(flags.filter { s.modifiers.contains($0.0) }.map(\.1)) }
        func ident(_ s: Shortcut) -> String { "\(s.group.isMenu ? "menu" : s.group.title) \(s.keys)" }
        let clashes = Dictionary(grouping: Shortcut.allCases, by: ident).filter { $0.value.count > 1 }.keys.sorted()
        var found: [(key: String, mods: NSEvent.ModifierFlags, title: String)] = []
        func walk(_ menu: NSMenu?) {
            for item in menu?.items ?? [] {
                found.append((item.keyEquivalent.lowercased(), item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]), item.title))
                walk(item.submenu)
            }
        }
        walk(NSApp.mainMenu)
        let missing = Shortcut.allCases.filter(\.group.isMenu).filter { s in
            // AppKit moves a punctuation key to the same physical key on other layouts (⌘= is ⌘* in Italian).
            let isPunctuation = s.key.character.isPunctuation || s.key.character.isSymbol
            return !found.contains {
                $0.mods == mask(s) && ($0.key == String(s.key.character).lowercased() || (isPunctuation && $0.title == s.title && !$0.key.isEmpty))
            }
        }
        // ⌘C is Edit > Copy itself.
        let taken = Shortcut.allCases.filter { $0.group.isFastActions && $0 != .copySelected }.filter { s in
            found.contains { $0.mods == mask(s) && $0.key == String(s.key.character).lowercased() }
        }
        let ok = clashes.isEmpty && missing.isEmpty && taken.isEmpty
        print("SELF shortcut table: \(ok ? "PASS" : "FAIL clashes=\(clashes) missing=\(missing.map(\.rawValue)) taken=\(taken.map(\.rawValue))")")
    }

    /// Settings > Git writes `git config --global`, here redirected to a /tmp file by APP_STORE.
    private static func checkGitIdentity() async {
        guard let file = AppSettings.shared.globalGitConfig, file.path.hasPrefix("/tmp") || file.path.hasPrefix("/private") else {
            print("SELF git identity writes global config: FAIL (no /tmp GIT_CONFIG_GLOBAL)")
            return
        }
        try? FileManager.default.removeItem(at: file)
        try? await GitConfig.set("user.name", "Snapshot User", globalFile: file)
        try? await GitConfig.set("user.email", "snapshot@example.com", globalFile: file)
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let ok = text.contains("name = Snapshot User") && text.contains("email = snapshot@example.com")
        print("SELF git identity writes global config: \(ok ? "PASS" : "FAIL")")
    }

    /// Search finds settings by label, page and keyword, and opens the page that holds them.
    private static func checkSettingsSearch(launcher: LauncherModel) {
        func found(_ query: String) -> [SettingsItem] { SettingsItem.allCases.filter { $0.matches(query) } }
        let matchesOK = found("dark mode") == [.theme] && found("GIT email") == [.email]
            && found("proxy") == [.httpProxy] && found("zzz").isEmpty
        func keys(_ query: String) -> [Shortcut] { Shortcut.allCases.filter { $0.matches(query) } }
        let keysOK = keys("⇧⌘T") == [.newTagOnCommit] && keys("fast stashes") == [.applyStash, .popStash, .dropStash]
            && keys(" ").count == Shortcut.allCases.count && keys("zzz").isEmpty
        launcher.selectSettingsRow(.setting(.editorFont))
        let pageOK = launcher.settingsTab == .appearance && launcher.settingsSearch.highlight?.item == .editorFont
        launcher.settingsSearch.clear()
        print("SELF settings search: \(matchesOK && pageOK && keysOK ? "PASS" : "FAIL [matches=\(matchesOK) page=\(pageOK) keys=\(keysOK)]")")
    }

    /// Settings > Repositories edits a repository with and without a tab, and an open tab never undoes it.
    private static func checkRepositorySettings(launcher: LauncherModel, model: RepoModel) async {
        guard let url = model.url else { return print("SELF repository settings: FAIL (no seed repository)") }
        let store = model.uiStateStore
        let options = FetchOptions(prune: true)

        let open = RepositorySettingsModel(url: url, launcher: launcher)
        await open.load()
        open.config.signingKey = "SNAPSHOT"
        open.saveConfig()
        open.setSavedFetch(options)
        model.persistUIState() // What the tab does when a folder is expanded.
        await open.load()
        let key = await RepositoryConfig.load(in: url).signingKey
        let saved = RepoModel.loadUIState(from: store, path: url.path).savedFetch
        let openOK = open.isOpen && key == "SNAPSHOT" && saved == options && model.savedFetch == options
        print("SELF repository settings with a tab: \(openOK ? "PASS" : "FAIL [open=\(open.isOpen) key=\(key) saved=\(saved == options) live=\(model.savedFetch == options) error=\(open.errorMessage ?? "none")]")")
        open.config.signingKey = ""
        open.saveConfig()
        open.setSavedFetch(nil)
        await open.load()

        model.closeRepository()
        let closed = RepositorySettingsModel(url: url, launcher: launcher)
        await closed.load()
        closed.setSavedFetch(options)
        let wasClosed = !closed.isOpen
        model.openRepository(url)
        await model.reload()
        let closedOK = wasClosed && model.savedFetch == options
        print("SELF repository settings without a tab: \(closedOK ? "PASS" : "FAIL")")
        closed.setSavedFetch(nil)
    }

    /// `symbolic-ref` switches branch like a checkout in Terminal, without touching the seeded working tree.
    private static func checkFiltersFollowCheckout(model: RepoModel) async {
        guard let url = model.url, let main = model.currentBranch,
              let other = model.branches.first(where: { $0.isLocal && !$0.isCurrent }) else {
            print("SELF included filters follow a checkout: FAIL (no branches)")
            return
        }
        model.setHistoryFilter(pattern: main.ref, type: .localBranch, mode: .included)
        let leftFocus = !model.uiState.historyOptions.focusOnCurrentBranch
        _ = try? await Git.run(["symbolic-ref", "HEAD", other.ref], in: url)
        await model.reload()
        let follows = model.filterMode(for: other.ref, type: .localBranch) == .included
        _ = try? await Git.run(["symbolic-ref", "HEAD", main.ref], in: url)
        model.removeHistoryFilters(forDeleted: [other], upstreamsToo: true)
        let removed = model.filterMode(for: other.ref, type: .localBranch) == .none
        model.clearHistoryFilters()
        await model.reload()
        print("SELF included filters follow a checkout: \(leftFocus && follows && removed ? "PASS" : "FAIL")")
    }

    /// Down and Return use a suggestion; a checkout updates which results are merged.
    private static func checkSearchSuggestions(model: RepoModel, window: NSWindow) async {
        func press(_ characters: String, code: UInt16) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                ) { window.sendEvent(event) }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard let url = model.url else { return }
        let typed = model.searchQuery
        // Focus the field as ⌘F does: a window that replaced the welcome window is not focused yet in a test run.
        for _ in 0..<20 where !(window.firstResponder is NSTextView) {
            model.focusSearchToken += 1
            try? await Task.sleep(for: .milliseconds(150))
        }
        await press(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125)
        await press("\r", code: 36)
        let picked = model.searchQuery
        print("SELF Down and Return use a suggestion: \(picked != typed && picked.contains(typed) ? "PASS" : "FAIL") [\(picked)]")

        guard let main = model.currentBranch,
              let older = model.branches.first(where: { $0.isLocal && $0.head != main.head }) else { return }
        model.searchMode = .sha
        model.searchQuery = main.head
        await model.runCommitSearch()
        let before = model.searchResults.first?.isMerged
        _ = try? await Git.run(["symbolic-ref", "HEAD", older.ref], in: url)
        await model.reload()
        try? await Task.sleep(for: .milliseconds(500))
        let after = model.searchResults.first?.isMerged
        _ = try? await Git.run(["symbolic-ref", "HEAD", main.ref], in: url)
        await model.reload()
        print("SELF merged status follows HEAD: \(before == true && after == false ? "PASS" : "FAIL")")
    }

    /// Opening an initialized submodule opens it as a repository tab.
    private static func checkOpenSubmodule(model: RepoModel) async {
        guard let launcher = launcherForSnapshot, let docs = model.submodules.first(where: { $0.path == "vendor/images" }) else {
            print("SELF opening a submodule opens it as a repo: FAIL (no submodules: \(model.submodules.map(\.path)))")
            return
        }
        let statuses = model.submodules.map { "\($0.path)=\($0.status)" }.joined(separator: ",")
        model.openSubmodule(docs)
        let opened = launcher.active
        await opened.reload()
        let ok = opened !== model && opened.url?.path == SeedData.submoduleRepoURL.appendingPathComponent("vendor/images").path && !opened.commits.isEmpty
        print("SELF opening a submodule opens it as a repo: \(ok ? "PASS" : "FAIL") [\(statuses)]")
        if opened !== model, let index = launcher.pages.firstIndex(where: { $0 === opened }) { launcher.close(at: index) }
        if let index = launcher.pages.firstIndex(where: { $0 === model }) { launcher.select(index) }
    }

    /// Real clicks on the boxes: tick a line and undo it, tick another, save, and read what reached the file.
    private static func checkConflictLines(sheet: NSWindow) async {
        func scrollViews(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        // SwiftUI exposes no view for a checkbox, so boxes are found by their distance from the end of the file.
        func click(pane: Int, fromEnd distance: CGFloat) async {
            let panes = scrollViews(in: sheet.contentView).sorted {
                let (a, b) = ($0.convert($0.bounds, to: nil), $1.convert($1.bounds, to: nil))
                return abs(a.maxY - b.maxY) > 1 ? a.maxY > b.maxY : a.minX < b.minX
            }
            guard panes.count == 3, let rows = panes[pane].documentView else { return }
            let y = rows.isFlipped ? rows.bounds.maxY - distance : rows.bounds.minY + distance
            let location = rows.convert(NSPoint(x: 20, y: y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
        func press(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ) { _ = sheet.performKeyEquivalent(with: event) }
            try? await Task.sleep(for: .seconds(0.5))
        }
        let row = ConflictPaneView.rowHeight
        await click(pane: 1, fromEnd: row * 4.5)  // Conflict 3, the second line of Theirs.
        await press("z", code: 6, .command)
        await click(pane: 1, fromEnd: row * 5.5)  // Conflict 3, the first line of Theirs: unticked.
        await press(String(UnicodeScalar(NSUpArrowFunctionKey)!), code: 126, [.command, .function, .numericPad])
        await click(pane: 0, fromEnd: ConflictPaneView.headerHeight + row * 11.5)  // Conflict 2, the line of Mine.
        await press("\r", code: 36)
        try? await Task.sleep(for: .seconds(1))
        let text = (try? String(contentsOf: SeedData.conflictRepoURL.appendingPathComponent("Theme.swift"), encoding: .utf8)) ?? ""
        let ok = text.contains("[11, 13, 16]") && text.contains("case .large: 1.2\n") && !text.contains("1.25")
            && !text.contains(".compact: 0.9") && !text.contains("<<<<<<<")
        print("SELF conflict editor ticks single lines: \(ok ? "PASS" : "FAIL\n\(text)")")
    }

    /// The whole flow by keyboard: choose a side for each conflict, be asked before closing, save and stage.
    private static func checkConflictEditor(model: RepoModel, sheet: NSWindow) async {
        func press(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) async {
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ) {
                // Straight to the window, so it also works while another app is in front.
                if !window.performKeyEquivalent(with: event) { print("SELF conflict editor: key \(code) had no effect") }
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let choose: NSEvent.ModifierFlags = [.command, .option, .function, .numericPad]
        let move: NSEvent.ModifierFlags = [.command, .function, .numericPad]
        let file = SeedData.conflictRepoURL.appendingPathComponent("Theme.swift")
        let before = try? Data(contentsOf: file)

        func scrollViews(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        let panes = scrollViews(in: sheet.contentView)
        func offsets() -> [Int] { panes.map { Int($0.contentView.bounds.minY.rounded()) } }
        let start = offsets()
        if let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -60, wheel2: 0, wheel3: 0) {
            for phase in [CGScrollPhase.began, .changed, .ended] {
                wheel.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
                if phase == .ended { wheel.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0) }
                if let event = NSEvent(cgEvent: wheel) { panes.last?.scrollWheel(with: event) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        try? await Task.sleep(for: .seconds(0.5))
        let scrolled = offsets()
        let together = panes.count == 3 && (scrolled.max() ?? 0) - (scrolled.min() ?? 0) <= 1 && scrolled != start
        print("SELF conflict editor panes scroll together: \(together ? "PASS" : "FAIL \(start) -> \(scrolled)")")

        await press(left, code: 123, choose, in: sheet)
        await press("\r", code: 36, in: sheet)
        let refused = model.activeSheet != nil && (try? Data(contentsOf: file)) == before
        print("SELF conflict editor does not save with conflicts left: \(refused ? "PASS" : "FAIL")")

        await press("\u{1B}", code: 53, in: sheet)
        let dialog = sheet.attachedSheet
        print("SELF conflict editor asks before dropping choices: \(dialog != nil && model.activeSheet != nil ? "PASS" : "FAIL")")
        if let dialog { await press("\u{1B}", code: 53, in: dialog) }

        await press(down, code: 125, move, in: sheet)
        await press(right, code: 124, choose, in: sheet)
        await press("z", code: 6, .command, in: sheet)
        await press(right, code: 124, choose, in: sheet)
        await press(down, code: 125, move, in: sheet)
        await press(left, code: 123, choose, in: sheet)
        await press("\r", code: 36, in: sheet)
        try? await Task.sleep(for: .seconds(1))
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let merged = text.contains("\"ocean\"") && text.contains("[10, 12, 14, 18]") && text.contains("case .large: 1.2\n")
            && !text.contains("<<<<<<<")
        let staged = model.activeSheet == nil && model.staged.contains { $0.path == "Theme.swift" }
        print("SELF conflict editor saves and stages by keyboard: \(merged && staged ? "PASS" : "FAIL \(staged)\n\(text)")")
    }

    /// Real clicks and arrow keys in the commit Files tree: a click selects and toggles a folder, ←/→ walk it.
    private static func checkRevisionTree(model: RepoModel, window: NSWindow) async {
        func tables(in view: NSView?) -> [NSTableView] {
            guard let view else { return [] }
            return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        // The sidebar is a table too; the Files tree is the one further right.
        guard let tree = tables(in: window.contentView).max(by: {
            $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX
        }) else {
            print("SELF commit Files tree: FAIL (no tree)")
            return
        }
        func click(row: Int) async {
            let rect = tree.convert(tree.rect(ofRow: row), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: rect.midX, y: rect.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .seconds(0.6))
        }
        func press(_ key: Int, code: UInt16) async {
            let characters = String(UnicodeScalar(key)!)
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ) {
                window.sendEvent(event)
            }
            try? await Task.sleep(for: .seconds(0.4))
        }
        func state() -> String { "\(tree.numberOfRows) \(model.selectedRevisionFile ?? "-")" }

        TestRun.bringForward(window)
        var seen: [String] = []
        for step in ["click folder", "click folder", "click file", "left", "left", "right", "right"] {
            switch step {
            case "click folder": await click(row: 1)
            case "click file": await click(row: 3)
            case "left": await press(NSLeftArrowFunctionKey, code: 123)
            default: await press(NSRightArrowFunctionKey, code: 124)
            }
            seen.append(state())
        }
        let file = "Sources/AppConfig.swift"
        let expected = [
            "4 Sources", "7 Sources", "7 Sources/DiffFormatting.swift",
            "7 Sources", "4 Sources", "7 Sources", "7 \(file)",
        ]
        print("SELF commit Files tree clicks and arrow keys: \(seen == expected ? "PASS" : "FAIL \(seen)")")
    }

    /// Amend fills Staged with the whole commit, and ends when HEAD moves; a message the user edited stays.
    private static func checkAmend(model: RepoModel) async {
        guard let url = model.url, let head = model.headSHA else { return print("SELF amend: FAIL (no HEAD)") }
        let plain = model.staged.map(\.path)
        await model.setAmend(true)
        let amended = model.staged.map(\.path)
        await model.setAmend(false)
        let back = model.staged.map(\.path)
        await model.setAmend(true)
        model.commitMessage += " edited"
        let edited = model.commitMessage
        _ = try? await Git.run(["commit", "--allow-empty", "--only", "-m", "From the terminal"], in: url)
        await model.reload()
        let ended = !model.useAmend && model.commitMessage == edited && model.staged.map(\.path) == plain
        _ = try? await Git.run(["reset", "--soft", head], in: url)
        await model.reload()
        let ok = amended == ["CHANGELOG.md", "README.md"] && back == plain && plain == ["README.md"] && ended
        print("SELF amend lists the whole commit and ends when HEAD moves: \(ok ? "PASS" : "FAIL \(plain) \(amended) \(back) \(ended)")")
    }

    /// Each Git.run shows up in the log sheet's feed with args, duration and exit code.
    private static func checkCommandLog(model: RepoModel) {
        let path = model.url?.path ?? "-"
        let mine = CommandLogFeed.shared.entries.filter { $0.directory == path }
        let ok = mine.contains { $0.args.contains("status") && $0.exitCode == 0 && $0.duration > 0 }
            && mine.contains { $0.args == ["rev-parse", "--verify", "missing-branch"] && $0.exitCode != 0 && $0.output.contains("fatal") }
        print("SELF each Git.run appears in command log: \(ok ? "PASS" : "FAIL") (\(mine.count) entries)")
    }

    /// After init, the folder opens as a repository with an empty history.
    private static func checkInit() async {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Cairn-init-demo")
        try? await InitCommand.initialize(at: folder)
        let probe = LauncherModel(sessionStore: TabSessionStore(fileURL: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("Cairn-selftest-tabs.json")), restore: false)
        await probe.openOrInit(folder)
        await probe.active.reload()
        let ok = probe.sheet == nil && probe.active.url != nil && probe.active.commits.isEmpty
        print("SELF init opens repo with empty history: \(ok ? "PASS" : "FAIL")")
        probe.close(at: 0)
    }

    /// Groups on the welcome page; self-checks that dropping a repo on a group moves it there.
    private static func prepareWelcomeGroups(model: RepoModel, seedRepoURL: URL?) async {
        for group in model.recentGroups { model.deleteGroup(group) }
        model.createGroup(named: "Clients", in: "Work")
        model.createGroup(named: "Archive", in: nil)
        guard let seedRepoURL else { return }
        model.openRepository(SeedData.conflictRepoURL)
        model.openRepository(seedRepoURL)
        model.closeRepository()
        // Same call the group row's drop handler makes.
        model.moveRecentRepository(path: seedRepoURL.standardizedFileURL.path, toGroup: "Work")
        let work = model.welcomeTree.first { $0.id == "group:Work" }
        let ok = work?.children?.contains { $0.id == seedRepoURL.standardizedFileURL.path } == true
            && model.recentStore.load().first { $0.path == seedRepoURL.standardizedFileURL.path }?.group == "Work"
        print("SELF drag repo into group: \(ok ? "PASS" : "FAIL")")

        // More than five opened repositories, so Recent shows, and a worktree that nests under its main repository.
        await SeedData.prepareSubmoduleRepo()
        let worktree = SeedData.submoduleRepoURL.deletingLastPathComponent().appendingPathComponent("Cairn-seed-submodules-login")
        for url in [SeedData.imageRepoURL, SeedData.submoduleRepoURL, worktree] {
            _ = try? model.recentStore.recordOpen(url)
        }
        model.recentRepositories = model.recentStore.load()
        let heads = model.welcomeHeads
        let nested = model.welcomeWorktrees(heads: heads)[SeedData.submoduleRepoURL.path]?.map(\.path) == [worktree.path]
            && !model.welcomeTree(heads: heads).contains { $0.id == worktree.path }
        print("SELF worktree nests under its repository: \(nested ? "PASS" : "FAIL")")
    }

    /// "tabs": the seed repo, the conflict repo, and a New Tab (welcome page).
    private static func prepareTabs(launcher: LauncherModel, seedRepoURL: URL?) async {
        guard let seedRepoURL else { return }
        launcher.open(seedRepoURL)
        launcher.newTab()
        launcher.open(SeedData.conflictRepoURL)
        launcher.newTab()
        launcher.select(0)
        await launcher.active.reload()
    }

    /// Closes every extra tab, then self-checks that closing the last tab shows the welcome page.
    private static func resetTabs(launcher: LauncherModel, keeping model: RepoModel) {
        while launcher.pages.count > 1 {
            launcher.close(at: launcher.pages.lastIndex(where: { $0 !== model }) ?? 0)
        }
        let probe = LauncherModel(sessionStore: TabSessionStore(fileURL: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("Cairn-selftest-tabs.json")), restore: false)
        probe.open(SeedData.conflictRepoURL)
        probe.close(at: 0)
        let ok = probe.pages.count == 1 && probe.active.url == nil
        print("SELF closing last tab returns to welcome: \(ok ? "PASS" : "FAIL")")
    }

    private static func dismissSheets(model: RepoModel) {
        model.activeSheet = nil
        model.showsContainingRefs = false
        model.allRefsCommit = nil
        launcherForSnapshot?.sheet = nil
        model.clearHistoryFilters()
        model.setHistoryOption(\.focusOnCurrentBranch, false)
        model.closeCommitSearch()
        model.bisectState = nil
        model.bisectMessage = ""
        model.toasts = []
        model.remoteActivity = nil
        AppSettings.shared.value.showsAllDiffLines = false
    }

    private static func ensureRepoOpen(model: RepoModel, seedRepoURL: URL?) async {
        guard let seedRepoURL else { return }
        if model.url != seedRepoURL {
            model.openRepository(seedRepoURL)
            await model.reload()
        }
    }

    private static func prepare(page: String, model: RepoModel, seedRepoURL: URL?) async {
        dismissSheets(model: model)
        SnapshotChecks.clearPullRequests(model: model)

        switch page {
        case "welcome":
            model.closeRepository()
            await prepareWelcomeGroups(model: model, seedRepoURL: seedRepoURL)

        case "first-launch":
            // What a new user sees: no groups (run without APP_SEED for no repositories).
            model.closeRepository()
            for group in model.recentGroups { model.deleteGroup(group) }

        case "image-diff", "image-diff-swipe", "image-diff-blend":
            let mode: ImageDiffMode = page.hasSuffix("swipe") ? .swipe : page.hasSuffix("blend") ? .blend : .sideBySide
            AppSettings.shared.value.imageDiffMode = mode.rawValue
            if model.url != SeedData.imageRepoURL {
                await SeedData.prepareImageRepo()
                model.openRepository(SeedData.imageRepoURL)
            }
            model.sidebarSelection = .allBranches
            await model.reload()
            model.selectedCommit = model.commits.first?.id
            model.commitDetailTab = .changes
            await model.loadFiles()
            model.selectedCommitFile = "logo.png"

        case "diff-lfs":
            guard let url = try? await SnapshotChecks.prepareLFSRepo() else { return print("SEED LFS repository failed") }
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.selectedCommit = model.commits.first?.id
            model.commitDetailTab = .changes
            await model.loadFiles()
            model.selectedCommitFile = model.files.first?.id

        case "revision-files":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.selectedCommit = model.commits.first?.id
            await model.loadFiles()
            model.commitDetailTab = .files
            model.selectedRevisionFile = "Sources/AppConfig.swift"

        case "submodules":
            await SeedData.prepareSubmoduleRepo()
            model.openRepository(SeedData.submoduleRepoURL)
            await model.reload()
            model.sidebarSelection = .allBranches

        case "add-worktree-sheet":
            if model.url != SeedData.submoduleRepoURL {
                await SeedData.prepareSubmoduleRepo()
                model.openRepository(SeedData.submoduleRepoURL)
                await model.reload()
            }
            model.activeSheet = .addWorktree

        case "command-log-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            await model.reload()
            if let url = model.url { _ = try? await Git.run(["rev-parse", "--verify", "missing-branch"], in: url) }
            model.activeSheet = .commandLog

        case "real-repo":
            guard let path = ProcessInfo.processInfo.environment["APP_SNAPSHOT_REPO"] else { return }
            model.openRepository(URL(fileURLWithPath: path))
            let start = Date()
            await model.reload()
            print("PERF reload \((path as NSString).lastPathComponent): \(Int(Date().timeIntervalSince(start) * 1000)) ms, \(model.commits.count) commits, \(model.branches.count) branches, \(model.localChanges.count) changes")
            model.sidebarSelection = .allBranches
            model.selectedCommit = model.commits.first?.id
            await model.loadFiles()

        case "compare-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            if let oldest = model.commits.last, let newest = model.commits.first {
                model.activeSheet = .compare(start: oldest.id, end: newest.id)
            }

        case "file-history-sheet", "file-history-compare":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            fileHistoryComparesTwo = page == "file-history-compare"
            model.activeSheet = .fileHistory(path: "Sources/AppConfig.swift", isDirectory: false)

        case "blame-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.activeSheet = .blame(path: "Sources/AppConfig.swift", revision: "HEAD")

        case "init-sheet":
            SnapshotChecks.clearCloneList()
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Cairn-init-demo")
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let launcher = launcherForSnapshot {
                await launcher.openOrInit(folder)
            }

        case "trust-repo-sheet":
            let untrusted = URL(fileURLWithPath: "/Volumes/Shared/team-project", isDirectory: true)
            let reason = "fatal: detected dubious ownership in repository at '/Volumes/Shared/team-project'"
            launcherForSnapshot?.sheet = .trustRepo(untrusted, safeDirectory: untrusted.path, reason: reason)

        case "clone-sheet":
            SnapshotChecks.clearCloneList()
            // Real clone so the sheet shows live git output.
            AppSettings.shared.value.defaultCloneDir = NSTemporaryDirectory()
            try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "t3code")
            launcherForSnapshot?.sheet = .clone(url: "https://github.com/pingdotgg/t3code", start: true)
            try? await Task.sleep(for: .seconds(2))

        case let page where page.hasPrefix("clone-sheet-"):
            SnapshotChecks.prepareCloneList(page)
            launcherForSnapshot?.sheet = .clone()
            try? await Task.sleep(for: .seconds(1))
            if page == "clone-sheet-github" { await SnapshotChecks.checkCloneListFollowsToken() }

        case "command-palette-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            launcherForSnapshot?.sheet = .palette()

        case "command-palette-blame":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            launcherForSnapshot?.sheet = .palette(step: .blame)

        case "history":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .changes
            model.diffSideBySide = false
            await model.reload()
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }

        case "history-several":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            // A run of three and one on its own.
            for (i, commit) in (model.commits.dropFirst().prefix(3) + model.commits.suffix(1)).enumerated() {
                model.click(commit, i == 0 ? .only : .toggle)
            }

        case "merge-commits-sheet", "squash-sheet":
            guard let url = try? await SnapshotChecks.prepareSeveralRepo() else { return print("SEED several commits failed") }
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            await model.reload()
            for commit in model.commits where commit.isMerged == (page == "squash-sheet") && commit.subject != "First" {
                model.click(commit, .toggle)
            }
            guard let batch = model.selectedBatch else { return print("SEED several commits failed") }
            if page == "merge-commits-sheet" { model.activeSheet = .mergeCommits(batch.commits) }
            if page == "squash-sheet" {
                guard let base = model.squashBase(of: batch) else { return print("SEED squash failed") }
                model.activeSheet = .interactiveRebase(base, squashing: Set(batch.commits.map(\.id)))
            }

        case "history-filtered":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            model.diffSideBySide = false
            await model.reload()
            if let feature = model.branches.first(where: { $0.name == "feature/design-tokens" }) {
                model.setHistoryFilter(pattern: feature.ref, type: .localBranch, mode: .included)
            }
            if let tag = model.tags.first {
                model.setHistoryFilter(pattern: tag.name, type: .tag, mode: .included)
            }
            model.setHistoryFilter(pattern: "refs/heads/feature/removed", type: .localBranch, mode: .included)
            await model.reload()
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }

        case "history-focus":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            model.diffSideBySide = false
            await model.reload()
            if let feature = model.branches.first(where: { $0.name == "feature/design-tokens" }) {
                model.setHistoryFilter(pattern: feature.ref, type: .localBranch, mode: .included)
            }
            model.setHistoryOption(\.focusOnCurrentBranch, true)
            await model.reload()
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }

        case "history-search":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            await model.reload()
            model.isSearchingCommits = true
            model.searchMode = .message
            model.searchQuery = "tokens"
            await model.runCommitSearch()
            if let first = model.searchResults.first {
                model.selectedCommit = first.id
                await model.loadFiles()
            }

        case "history-search-author", "history-search-path":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            await model.reload()
            model.isSearchingCommits = true
            model.searchMode = page == "history-search-author" ? .author : .path
            model.searchQuery = page == "history-search-author" ? "ale" : "swift"

        case "commit-detail":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            model.diffSideBySide = false
            await model.reload()
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }

        case "commit-detail-merge":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            await model.reload()
            if let merge = model.commits.first(where: \.isMerge) {
                model.selectedCommit = merge.id
                await model.loadFiles()
            }

        case "commit-detail-signed":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            model.diffSideBySide = false
            await model.reload()
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }
            try? await Task.sleep(for: .milliseconds(250))
            model.selectedCommitSignature = CommitSignature(
                status: .good,
                signer: "Alex Rivera <alex@example.com>",
                key: "4AEE18F83AFDEB23",
                trustLevel: "ultimate",
                format: .gpg
            )

        case "working-copy":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            model.diffSideBySide = false
            await model.loadLocalChanges()
            if let modified = model.unstaged.first(where: { $0.path.hasSuffix("AppConfig.swift") }) ?? model.unstaged.first {
                model.selectUnstaged([modified.id])
            }
            model.commitMessage = "Add design tokens for M1 views"

        case "commit-changes", "commit-changes-binary":
            guard let url = try? await SnapshotChecks.prepareChangesRepo() else { return print("SEED changes repository failed") }
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            model.diffSideBySide = false
            await model.reload()
            model.selectedCommit = model.commits.first?.id
            model.commitDetailTab = .changes
            await model.loadFiles()
            model.selectedCommitFile = model.files.first { $0.path.hasSuffix(page.hasSuffix("binary") ? ".bin" : "ExportQueue.swift") }?.id

        case "working-copy-many", "working-copy-several":
            guard let url = try? await SnapshotChecks.prepareChangesRepo() else { return print("SEED changes repository failed") }
            model.openRepository(url)
            model.sidebarSelection = .localChanges
            model.diffSideBySide = false
            await model.reload()
            let count = page.hasSuffix("several") ? 3 : 1
            model.selectUnstaged(Set(model.unstaged.filter { $0.path.hasSuffix(".swift") }.prefix(count).map(\.id)))
            if count > 1 {
                // With focus, so the badges are seen on the accent fill too.
                try? await Task.sleep(for: .seconds(0.5))
                func tables(in view: NSView?) -> [NSTableView] {
                    guard let view else { return [] }
                    return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
                }
                let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !$0.isSheet }
                if let list = tables(in: window?.contentView).first(where: { $0.selectedRowIndexes.count == count }) {
                    window?.makeFirstResponder(list)
                }
            }

        case "working-copy-clean":
            guard let (probe, url) = try? await SnapshotChecks.probe("clean") else { return print("SEED clean repository failed") }
            probe.closeRepository()
            model.openRepository(url)
            model.sidebarSelection = .localChanges
            await model.reload()

        case "working-copy-amend":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            model.diffSideBySide = false
            await model.reload()
            await checkAmend(model: model)
            await model.setAmend(true)
            if let committed = model.staged.first(where: { $0.path == "CHANGELOG.md" }) {
                model.selectStaged([committed.id])
            }

        case "working-copy-options":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.reload()
            await model.setAmend(true)
            model.amendOptions.resetAuthor = true
            model.setCommitOption(\.signsOffCommits, true)
            model.setCommitOption(\.skipsCommitHooks, true)

        case "commit-contained-popover", "commit-contained-none-popover", "commit-contained-loading-popover":
            guard let (url, lost) = try? await SnapshotChecks.prepareContainedRepo() else { return print("SEED containing refs failed") }
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            model.commitDetailTab = .info
            await model.reload()
            model.selectedCommit = page.contains("none") ? lost : model.commits.last?.id
            await model.loadFiles()
            try? await Task.sleep(for: .seconds(0.5))
            model.showsContainingRefs = true
            if page.contains("loading") {
                try? await Task.sleep(for: .seconds(0.7))
                model.containingRefs = model.selectedCommit.map { ($0, nil) }
            }

        case "history-many-refs", "history-all-refs-popover":
            guard let (url, _) = try? await SnapshotChecks.prepareContainedRepo() else { return print("SEED many refs failed") }
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.selectedCommit = model.commits.last?.id
            await model.loadFiles()
            if page.hasSuffix("popover") {
                try? await Task.sleep(for: .seconds(0.5))
                model.allRefsCommit = model.commits.dropFirst().first?.id
            }

        case "working-copy-recent":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.reload()
            for message in ["Add design tokens", "Fix the sidebar width", "Show progress while exporting"] {
                model.uiState.addRecentCommitMessage(message)
            }

        case "working-copy-conflict", "working-copy-conflict-deleted":
            model.openRepository(SeedData.conflictRepoURL)
            model.sidebarSelection = .localChanges
            await model.reload()
            if let conflicted = model.unstaged.first(where: { $0.isConflicted && $0.conflictReason.canUseMergeTool != page.hasSuffix("-deleted") }) {
                model.selectUnstaged([conflicted.id])
            }

        case "conflict-editor-sheet", "conflict-editor-resolved-sheet", "conflict-editor-lines-sheet", "conflict-editor-changed-sheet":
            model.openRepository(SeedData.conflictRepoURL)
            model.sidebarSelection = .localChanges
            // A run before this one may have resolved it.
            _ = try? await Git.run(["checkout", "--merge", "--", "Theme.swift"], in: SeedData.conflictRepoURL)
            await model.reload()
            guard let change = model.unstaged.first(where: { $0.path == "Theme.swift" && $0.isConflicted }) else {
                print("SELF conflict editor: FAIL (no conflict)")
                return
            }
            model.selectUnstaged([change.id])
            let choices: [ConflictResolution?] = switch page {
            case "conflict-editor-resolved-sheet": [.mine, .theirs, .bothTheirsFirst]
            case "conflict-editor-lines-sheet": [.mine, nil, .lines(mine: [0], theirs: [0], theirsFirst: true)]
            case "conflict-editor-changed-sheet": [.mine, nil, nil]
            default: []
            }
            model.activeSheet = .resolveConflicts(change, previewResolutions: choices)
            if page == "conflict-editor-changed-sheet" {
                try? await Task.sleep(for: .seconds(0.9))
                let file = SeedData.conflictRepoURL.appendingPathComponent(change.path)
                if let text = try? String(contentsOf: file, encoding: .utf8) {
                    try? (text + "// Edited elsewhere\n").write(to: file, atomically: true, encoding: .utf8)
                }
                await model.loadLocalChanges()
            }

        case "working-copy-stash-conflict", "working-copy-stash-resolved", "conflict-editor-stash-sheet":
            await showStashConflict(page, model: model)

        case "stashes":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .stashes
            model.diffSideBySide = false
            await model.reload()
            model.selectedStash = model.stashes.first?.id
            await model.loadStashChanges()
            model.selectedStashChange = model.stashChanges.first?.id

        case "stash-branch-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .stashes
            await model.reload()
            if let stash = model.stashes.first { model.activeSheet = .branchFromStash(stash) }

        case "diff-side-by-side":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            model.diffSideBySide = true
            await model.loadLocalChanges()
            if let modified = model.unstaged.first(where: { $0.path.hasSuffix("AppConfig.swift") }) ?? model.unstaged.first {
                model.selectUnstaged([modified.id])
            }
            model.commitMessage = "Add design tokens for M1 views"

        case "diff-all-lines", "diff-all-lines-side-by-side", "diff-context-popover":
            guard let url = try? await SnapshotChecks.prepareLongFileRepo() else { return print("SEED long file failed") }
            model.openRepository(url)
            model.sidebarSelection = .localChanges
            model.diffSideBySide = page.hasSuffix("side-by-side")
            await model.reload()
            AppSettings.shared.value.showsAllDiffLines = !page.hasSuffix("popover")
            model.selectUnstaged(Set(model.unstaged.prefix(1).map(\.id)))
            if page.hasSuffix("popover") {
                try? await Task.sleep(for: .seconds(0.6))
                model.showsDiffContextOptionsToken += 1
            }

        case "recover-sheet", "recover-empty":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.loadLocalChanges()
            if let url = model.url {
                try? await RecoveryStore.shared.deleteAll(forRepoAt: url)
                if page == "recover-sheet" {
                    if let branch = model.branches.first(where: { !$0.isRemote && !$0.isCurrent }) {
                        _ = try? await RecoveryStore.shared.capture(
                            RecoveryPlan.parse(BranchCommand.deleteLocalArgs(name: branch.name, force: true)) ?? RecoveryPlan(title: ""), in: url)
                    }
                    let paths = model.unstaged.map(\.path)
                    _ = try? await RecoveryStore.shared.capture(RecoveryPlan(title: "Discard Changes", files: .paths(paths)), in: url)
                }
            }
            model.toasts = []
            model.activeSheet = .recoverLostWork(selected: nil)

        case "discard-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.loadLocalChanges()
            model.activeSheet = .discard(model.unstaged)

        case "checkout-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { !$0.isRemote && !$0.isCurrent }) ?? model.branches.first(where: \.isRemote) {
                model.activeSheet = .checkout(branch)
            }

        case "checkout-overwrite-sheet":
            // Local main is ahead of origin/main, so its name is taken.
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { $0.isRemote && $0.name == "origin/main" }) {
                model.activeSheet = .checkout(branch)
            }

        case "remote-pruning":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let remote = model.remotes.first {
                model.showPruneResult(0, remote: remote)
                model.showPruneResult(3, remote: remote)
                model.remoteActivity = (remote.name, "Pruning \(remote.name)")
            }

        case "checkout-error-toast":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.showToast(
                AppToast(
                    checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                        branchName: "feature/worktree-demo",
                        worktreePath: "\(NSHomeDirectory())/code/cairn-worktree-demo",
                        currentBranch: model.currentBranch?.name ?? "main",
                        rawError: "fatal: 'feature/worktree-demo' is already used by worktree at '\(NSHomeDirectory())/code/cairn-worktree-demo'"
                    )
                )
            )

        case "push-new-branch-toast":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.checkPullRequestOffer()
            for (branch, noun) in [("feature/a-branch-name-long-enough-to-need-a-second-line", "Pull Request"), ("feature/login", "Merge Request")] {
                model.showToast(AppToast(
                    kind: .info, title: "Pushed \(branch)", message: "It is a new branch on origin.",
                    action: .createPullRequest(URL(string: "https://example.com")!, noun: noun)
                ))
            }

        case "branch-sidebar", "pr-sidebar-empty", "pr-sidebar-no-account", "pr-sidebar-rate-limited":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            switch page {
            case "pr-sidebar-empty": await SnapshotChecks.seedPullRequests(model: model, isEmpty: true)
            case "pr-sidebar-no-account": await SnapshotChecks.seedPullRequests(model: model, account: false)
            case "pr-sidebar-rate-limited":
                await SnapshotChecks.seedPullRequests(model: model)
                await SnapshotChecks.limitPullRequests(model: model)
            default: await SnapshotChecks.seedPullRequests(model: model)
            }

        case "pr-conversation", "pr-conversation-draft", "pr-conversation-merged", "pr-checks-failing", "pr-edit-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.openPullRequest(page.contains("edit") ? "edit" : page.split(separator: "-").last.map(String.init) ?? "", model: model)

        case "pr-merge-sheet", "pr-merge-blocked", "pr-merge-conflicts", "pr-merge-auto":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.openMerge(page, model: model)

        case "pr-azure-conversation", "pr-azure-merge-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.openAzure(page, model: model)

        case "pr-checkout-sheet", "pr-checkout-worktree":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.openCheckout(asWorktree: page.hasSuffix("worktree"), model: model)

        case "pr-create-sheet", "pr-create-not-pushed", "pr-create-no-account", "pr-create-reviewers-popover":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await SnapshotChecks.openCreate(page, model: model)

        case "pr-review-popover", "pr-review-own-popover":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            await SnapshotChecks.openReview(isOwn: page.contains("own"), model: model)

        case "pr-commits", "pr-files", "pr-files-outdated", "pr-files-thread", "pr-files-new-comment", "pr-files-suggestion", "pr-files-outdated-thread":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.diffSideBySide = page == "pr-files-suggestion"
            await SnapshotChecks.openPullRequestChanges(page, model: model)

        case "create-branch-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let commit = model.commits.first {
                model.activeSheet = .createBranch(.commit(commit))
            }

        case "delete-branch-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { !$0.isCurrent && $0.isLocal }) {
                model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [branch], allowMultiSelect: false))
            }

        case "create-tag-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let commit = model.commits.first {
                model.activeSheet = .createTag(commit)
            }

        case "merge-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { $0.isLocal && !$0.isCurrent }) {
                model.activeSheet = .merge(branch)
            }

        case "add-remote-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.activeSheet = .addRemote

        case "edit-remote-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let url = model.url, let origin = model.remotes.first {
                let key = "/tmp/Cairn-seed-key"
                try? Data().write(to: URL(fileURLWithPath: key))
                try? await GitConfig.set("remote.\(origin.name).sshkey", key, scope: .local, in: url)
                model.activeSheet = .editRemote(Remote(name: origin.name, url: "git@github.com:myorg/app.git"))
            }

        case "set-upstream-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { $0.isLocal && !$0.isCurrent }) ?? model.currentBranch {
                model.activeSheet = .setUpstream(branch)
            }

        case "stash-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.loadLocalChanges()
            model.activeSheet = .stash(nil)

        case "cherry-pick-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let mergeCommit = model.commits.first(where: { $0.parents.count > 1 }) ?? model.commits.first {
                model.activeSheet = .cherryPick([mergeCommit])
            }

        case "reset-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let commit = model.commits.dropFirst().first ?? model.commits.first {
                model.activeSheet = .reset(commit, initialMode: .hard)
            }

        case "rebase-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let branch = model.branches.first(where: { $0.isLocal && !$0.isCurrent }) {
                model.activeSheet = .rebase(.branch(branch))
            }

        case "interactive-rebase-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            if let base = model.commits.last {
                model.activeSheet = .interactiveRebase(base)
            }

        case "fetch-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .fetch

        case "pull-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .pull

        case "push-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .push

        case "push-sheet-rejected":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            PushSheet.testFailure = AccountSignInError(
                reason: .rejected, account: HostingAccount(provider: .github, organization: "Contoso", username: "alex"),
                host: "github.com", detail: "fatal: Authentication failed for 'https://github.com/contoso/app/'"
            )
            model.activeSheet = .push
            try? await Task.sleep(for: .seconds(0.3))
            PushSheet.testFailure = nil

        case "add-to-ignore-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.loadLocalChanges()
            model.activeSheet = .addToIgnore(pattern: "Sources/Generated/output.log")

        case "apply-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .applyPatch

        case "lfs-locks-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .lfsLocks(previewLocks: [
                LFSLock(id: "401", path: "Assets/Branding/AppIcon.psd", owner: .init(name: "Alex Rivera")),
                LFSLock(id: "402", path: "Media/DemoRecording.mov", owner: .init(name: "Sam Chen")),
            ])

        case "gitflow-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .gitFlowInit

        case "custom-action-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.saveCustomActions([
                CustomAction(name: "Run Swift Tests", scope: .repository, executable: "/usr/bin/swift", arguments: "test --package-path ${REPO}"),
                CustomAction(name: "Inspect Commit", scope: .commit, executable: "/usr/bin/git", arguments: "show --stat ${SHA}"),
            ])
            model.activeSheet = .customActions

        case "statistics", "statistics-author":
            // APP_SNAPSHOT_REPO shows a repository with real history; the seed's commits are all from today.
            if let path = ProcessInfo.processInfo.environment["APP_SNAPSHOT_REPO"] {
                model.openRepository(URL(fileURLWithPath: path))
                await model.reload()
            } else {
                await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            }
            model.statisticsAuthor = page == "statistics-author" ? "alex@cairn.dev" : nil
            model.sidebarSelection = .statistics

        case "bisect-banner":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            await model.reload()
            model.bisectState = BisectState(startRef: "main")
            model.bisectMessage = "Bisecting: 2 revisions left to test after this (roughly 1 step)"
            if let firstCommit = model.commits.first {
                model.selectedCommit = firstCommit.id
                await model.loadFiles()
            }

        case "conventional-commit-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .localChanges
            await model.loadLocalChanges()
            model.activeSheet = .conventionalCommit

        case "reflog-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            model.activeSheet = .reflog

        case "workspaces-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            model.sidebarSelection = .allBranches
            if let launcher = launcherForSnapshot {
                let work = Workspace(
                    name: "Work",
                    color: "blue",
                    repos: [seedRepoURL?.path ?? "/tmp/Cairn-seed-repo", SeedData.conflictRepoURL.path],
                    activeRepo: seedRepoURL?.path
                )
                let oss = Workspace(
                    name: "Open Source",
                    color: "mint",
                    repos: ["/Users/demo/Projects/swift-nio"],
                    activeRepo: "/Users/demo/Projects/swift-nio"
                )
                let experiments = Workspace(
                    name: "Experiments",
                    color: "orange",
                    repos: []
                )
                launcher.replaceWorkspacesForSnapshot([work, oss, experiments], activeID: work.id)
                launcher.sheet = .workspaces
            }

        case "new-tab-sheet":
            await ensureRepoOpen(model: model, seedRepoURL: seedRepoURL)
            launcherForSnapshot?.sheet = .newTab

        default:
            break
        }
    }

    /// Picking each Settings page through the sidebar's own table, at every zoom, must never move the
    /// sidebar: a page wider than the window used to shift the whole split view sideways.
    private static func checkSettingsSidebarStill(_ window: NSWindow, launcher: LauncherModel) async {
        func place() -> String {
            var parts: [String] = []
            func walk(_ view: NSView) {
                if let table = view as? NSTableView, table.convert(table.bounds, to: nil).minX < Layout.settingsSidebarWidth,
                   table.numberOfRows > 0, let row = table.rowView(atRow: 0, makeIfNecessary: false) {
                    let f = row.convert(row.bounds, to: nil)
                    parts.append("\(Int(f.minX)),\(Int(f.minY))")
                }
                view.subviews.forEach(walk)
            }
            if let root = window.contentView?.superview { walk(root) }
            return parts.joined(separator: " ")
        }
        var moved: [String] = []
        for zoom in AppPreferences.zoomSteps {
            AppSettings.shared.value.uiZoom = zoom
            // Only a key window lays out the wider page that moved the sidebar.
            TestRun.bringForward(window)
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(0.3))
            // The size the window opens at: a wider one hides a page that does not fit.
            window.setContentSize(NSSize(width: Layout.settingsWindowWidth, height: Layout.settingsWindowHeight))
            try? await Task.sleep(for: .seconds(0.3))
            var tables: [NSTableView] = []
            func find(_ view: NSView) {
                if let table = view as? NSTableView, table.convert(table.bounds, to: nil).minX < Layout.settingsSidebarWidth { tables.append(table) }
                view.subviews.forEach(find)
            }
            if let root = window.contentView?.superview { find(root) }
            let start = place()
            // Pages, then About and Report a Bug in the second list.
            for (list, row) in [(0, 1), (0, 0), (0, 3), (0, 2), (1, 0), (0, 0), (1, 1), (0, 1)] where list < tables.count {
                tables[list].selectRowIndexes([row], byExtendingSelection: false)
                NotificationCenter.default.post(name: NSTableView.selectionDidChangeNotification, object: tables[list])
                for _ in 0..<30 {
                    if place() != start { moved.append("\(Int(zoom * 100))% \(launcher.settingsTab.rawValue)") ; break }
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
        }
        AppSettings.shared.value.uiZoom = 1
        try? await Task.sleep(for: .seconds(0.3))
        window.setContentSize(NSSize(width: Layout.settingsWindowWidth, height: Layout.settingsWindowHeight))
        print("SELF settings sidebar stays put on every page and zoom: \(moved.isEmpty ? "PASS" : "FAIL \(Set(moved).sorted())")")
    }

    private static func capture(to path: String, window: NSWindow? = nil) async {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        // One screen for every shot: with a Retina and a 1x display, runs minutes apart would not compare pixel for pixel.
        if let screen = NSScreen.screens.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
           window.screen != screen {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        TestRun.bringForward(window)
        try? await Task.sleep(for: .milliseconds(250))
        let size = window.contentView?.bounds.size ?? .zero
        GridProbes.shared.write(to: path.replacingOccurrences(of: ".png", with: "-layout.json"), window: size)
        try? FileManager.default.removeItem(atPath: path)
        for _ in 1...3 {
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try? shot.run()
            shot.waitUntilExit()
            if FileManager.default.fileExists(atPath: path) {
                print("SNAPSHOT \(path)")
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (fallback: no Screen Recording permission, sidebars and glass are blank)")
        }
    }
}
