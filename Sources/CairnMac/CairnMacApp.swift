import AppKit
import Foundation
import GitCore
import SwiftUI

@main
enum CairnLauncher {
    @MainActor
    static func main() {
        // Before askpass: git passes that flag in the environment to both.
        if let call = AccountCredentialHelper.invocation(in: CommandLine.arguments) {
            let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            let answer = AccountCredentialHelper.respond(
                to: call.operation, account: call.account, input: input, store: HostingAccountsModel.defaultStore()
            )
            FileHandle.standardOutput.write(Data(answer.utf8))
            exit(0)
        }
        if Askpass.isAskpassInvocation() {
            let code = AskpassRunner.run(arguments: CommandLine.arguments)
            exit(code)
        }
        Git.askpassExecutablePath = Bundle.main.executablePath ?? CommandLine.arguments.first
        if let helper = Git.askpassExecutablePath {
            AccountSignIn.current = AccountSignIn(
                store: HostingAccountsModel.shared.store, helperPath: helper, prompts: AccountPrompts.prompts
            )
        }
        TestRun.prepare()
        CairnMacApp.main()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var launcher: LauncherModel?
    private var pendingURLs: [URL] = []
    private var lastHandledURL: (value: String, at: Date)?

    func attach(launcher: LauncherModel) {
        self.launcher = launcher
        AccountPrompts.launcher = launcher
        drainPendingURLs()
    }

    /// The user may have changed a token on the host's page meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) { AccountSignIn.forgetRefusals() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Repositories open as in-window tabs (LauncherModel), not native window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        if !TestRun.isActive { NSApp.setActivationPolicy(.regular) }
        NSApp.servicesProvider = self
        AppSettings.shared.applyTheme()
        AppSettings.shared.applyAppIcon()
        // Where + is ⇧=, the menu's ⌘= does not match ⌘+; nor does the keypad's +.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.charactersIgnoringModifiers == "+",
                  event.modifierFlags.intersection([.command, .control, .option]) == .command else { return event }
            AppSettings.shared.stepZoom(up: true)
            return nil
        }
        _ = CommandLogFeed.shared
        _ = AppUpdater.shared
        Task.detached(priority: .background) { await RecoveryStore.shared.prune() }
        TestRun.bringForward()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleOpenURL(url)
        }
    }

    func handleOpenURL(_ url: URL) {
        let now = Date()
        let key = url.absoluteString
        if let last = lastHandledURL, last.value == key, now.timeIntervalSince(last.at) < 0.25 {
            return
        }
        lastHandledURL = (key, now)

        guard let launcher else {
            pendingURLs.append(url)
            return
        }
        Task { await launcher.openIncomingURL(url) }
    }

    private func drainPendingURLs() {
        guard let launcher, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs = []
        Task {
            for url in urls {
                await launcher.openIncomingURL(url)
            }
        }
    }

    @objc func openInCairn(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = Self.fileURLs(from: pboard)
        guard !urls.isEmpty else {
            error.pointee = "No files or folders were provided." as NSString
            return
        }
        var seen: Set<String> = []
        for url in urls {
            let folder = CairnURL.resolveFolder(for: url)
            if seen.insert(folder.path).inserted {
                handleOpenURL(folder)
            }
        }
    }

    private static func fileURLs(from pboard: NSPasteboard) -> [URL] {
        if let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls
        }
        if let paths = pboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            return paths.map { URL(fileURLWithPath: $0) }
        }
        return []
    }

    func applicationWillTerminate(_ notification: Notification) {
        DebugBridge.stop()
        QuickLookController.shared.cleanup()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct CairnMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var launcher = LauncherModel()
    @ObservedObject private var menuBridge = MenuCommandBridge.shared

    init() {
        // Loads the saved zoom before any view reads a token: List rows built early keep what they read.
        _ = AppSettings.shared
    }

    var body: some Scene {
        let revision = menuBridge.revision
        let isMainKey = launcher.isMainWindowKey
        let canAct = isMainKey && launcher.active.url != nil

        Window("Cairn", id: "main") {
            LauncherView(launcher: launcher, isWelcomeWindow: false)
                .themed()
                .onAppear {
                    delegate.attach(launcher: launcher)
                }
                .onOpenURL { url in
                    delegate.handleOpenURL(url)
                }
                .overlay {
                    if GridOverlay.enabled {
                        GridOverlay()
                    }
                }
        }
        .defaultSize(width: Layout.windowDefaultWidth, height: Layout.windowDefaultHeight)
        .windowToolbarStyle(.unified)
        .commands {
            AppMenuCommands(
                launcher: launcher,
                isMainWindowKey: isMainKey,
                canActOnRepo: canAct,
                revision: revision
            )
        }

        // With no repository open: one dialog-sized window, like Xcode's welcome window.
        Window("Welcome to Cairn", id: "welcome") {
            LauncherView(launcher: launcher, isWelcomeWindow: true)
                .themed()
                .windowMinimizeBehavior(.disabled)
                .windowFullScreenBehavior(.disabled)
                .onOpenURL { url in
                    delegate.handleOpenURL(url)
                }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(launcher: launcher)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

private struct AppMenuCommands: Commands {
    let launcher: LauncherModel
    let isMainWindowKey: Bool
    let canActOnRepo: Bool
    let revision: Int

    private var activeRepo: RepoModel { launcher.active }

    var body: some Commands {
        SidebarCommands()
        ToolbarCommands()
        // Xcode 26 takes at most 10 items in one commands block.
        Group {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { AppUpdater.shared.check() }
                    .disabled(!AppUpdater.shared.canCheck)
            }
            CommandGroup(replacing: .help) {
                Link("Cairn on GitHub", destination: AppInfo.repositoryURL)
                Button("Keyboard Shortcuts") { launcher.requestSettings(.keyboardShortcuts) }
                Button("Report a Bug…") { launcher.requestSettings(.reportBug) }
            }
        }
        CommandGroup(after: .newItem) {
            Button("Open Repository…") {
                if launcher.activeRepoForMenuCommand != nil {
                    launcher.requestOpenRepository()
                }
            }
            .keyboardShortcut(.openRepository)
            .disabled(!isMainWindowKey)
            Button("Clone Repository…") {
                launcher.requestClone()
            }
            .keyboardShortcut(.cloneRepository)
            .disabled(!isMainWindowKey)
        }
        CommandGroup(before: .newItem) {
            Button("New Tab…") {
                launcher.requestNewTab()
            }
            .keyboardShortcut(.newTab)
            .disabled(!isMainWindowKey)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                if launcher.activeRepoForMenuCommand != nil {
                    launcher.closeActive()
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut(.closeTab)
        }
        CommandGroup(after: .windowArrangement) {
            Button("Show Previous Tab") {
                if launcher.activeRepoForMenuCommand != nil {
                    launcher.selectPrevious()
                }
            }
            .keyboardShortcut(.previousTab)
            .disabled(!isMainWindowKey)
            Button("Show Next Tab") {
                if launcher.activeRepoForMenuCommand != nil {
                    launcher.selectNext()
                }
            }
            .keyboardShortcut(.nextTab)
            .disabled(!isMainWindowKey)

            Divider()

            Menu("Workspaces") {
                ForEach(launcher.workspaces) { workspace in
                    Button {
                        launcher.switchWorkspace(to: workspace.id)
                    } label: {
                        if workspace.id == launcher.activeWorkspaceID {
                            Label(workspace.name, systemImage: "checkmark")
                        } else {
                            Text(workspace.name)
                        }
                    }
                }
                Divider()
                Button("Configure Workspaces…") {
                    launcher.requestConfigureWorkspaces()
                }
            }
            .disabled(!isMainWindowKey)

            Button("Configure Workspaces…") {
                launcher.requestConfigureWorkspaces()
            }
            .keyboardShortcut(.configureWorkspaces)
            .disabled(!isMainWindowKey)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") { launcher.requestFind() }
                .keyboardShortcut(.find)
                .disabled(!isMainWindowKey)
            Button("Find Next") { launcher.activeRepoForMenuCommand?.requestFindNext() }
                .keyboardShortcut(.findNext)
                .disabled(!canActOnRepo || !(activeRepo.isFindingInDiff || (activeRepo.isSearchingCommits && !activeRepo.searchResults.isEmpty)))
            Button("Find Previous") { launcher.activeRepoForMenuCommand?.requestFindPrevious() }
                .keyboardShortcut(.findPrevious)
                .disabled(!canActOnRepo || !(activeRepo.isFindingInDiff || (activeRepo.isSearchingCommits && !activeRepo.searchResults.isEmpty)))
            Button("Find in Diff…") { launcher.activeRepoForMenuCommand?.requestFindInDiff() }
                .keyboardShortcut(.findInDiff)
                .disabled(!canActOnRepo)
        }
        CommandGroup(before: .sidebar) {
            Button("Actual Size") { AppSettings.shared.value.uiZoom = 1 }
                .keyboardShortcut(.actualSize)
            Button("Zoom In") { AppSettings.shared.stepZoom(up: true) }
                .keyboardShortcut(.zoomIn)
            Button("Zoom Out") { AppSettings.shared.stepZoom(up: false) }
                .keyboardShortcut(.zoomOut)

            Divider()

            Button("Command Palette…") { launcher.requestCommandPalette() }
                .keyboardShortcut(.commandPalette)
                .disabled(!isMainWindowKey)
            Button("Repository Commands…") { launcher.requestCommandPalette() }
                .keyboardShortcut(.repositoryCommands)
                .disabled(!isMainWindowKey)
            Button("Switch Tab…") { launcher.requestCommandPalette() }
                .keyboardShortcut(.switchTab)
                .disabled(!isMainWindowKey)

            Divider()

            Button("History") { launcher.activeRepoForMenuCommand?.showPage(.allBranches) }
                .keyboardShortcut(.history)
                .disabled(!canActOnRepo)
            Button("Local Changes") { launcher.activeRepoForMenuCommand?.showPage(.localChanges) }
                .keyboardShortcut(.localChanges)
                .disabled(!canActOnRepo)
            Button("Stashes") { launcher.activeRepoForMenuCommand?.showPage(.stashes) }
                .keyboardShortcut(.stashes)
                .disabled(!canActOnRepo)
            Button("Statistics") { launcher.activeRepoForMenuCommand?.showPage(.statistics) }
                .keyboardShortcut(.statistics)
                .disabled(!canActOnRepo)

            Divider()

            ForEach(CommitDetailTab.allCases) { tab in
                Button(activeRepo.openPullRequestPage == nil ? "Commit \(tab.title)" : "Pull Request \(tab.pullRequestTab.title)") { launcher.activeRepoForMenuCommand?.showCommitDetailTab(tab) }
                    .keyboardShortcut(tab.shortcut)
                    .disabled(!canActOnRepo)
            }

            Divider()

            Button("Next Hunk") { launcher.activeRepoForMenuCommand?.requestStepHunk(delta: 1) }
                .keyboardShortcut(.nextHunk)
                .disabled(!canActOnRepo)
            Button("Previous Hunk") { launcher.activeRepoForMenuCommand?.requestStepHunk(delta: -1) }
                .keyboardShortcut(.previousHunk)
                .disabled(!canActOnRepo)
            Button("Show More Lines in Diff") { launcher.activeRepoForMenuCommand?.requestDiffLines(more: true) }
                .keyboardShortcut(.moreDiffLines)
                .disabled(!canActOnRepo || AppSettings.shared.value.showsAllDiffLines)
            Button("Show Fewer Lines in Diff") { launcher.activeRepoForMenuCommand?.requestDiffLines(more: false) }
                .keyboardShortcut(.fewerDiffLines)
                .disabled(!canActOnRepo || AppSettings.shared.value.showsAllDiffLines)
            Toggle("Show All Lines in Diff", isOn: Binding(
                get: { AppSettings.shared.value.showsAllDiffLines },
                set: { AppSettings.shared.value.showsAllDiffLines = $0 }
            ))
            .disabled(!canActOnRepo)
            Button("Next Changed File") { launcher.activeRepoForMenuCommand?.requestStepCommitFile(delta: 1) }
                .keyboardShortcut(.nextChangedFile)
                .disabled(!canActOnRepo)
            Button("Previous Changed File") { launcher.activeRepoForMenuCommand?.requestStepCommitFile(delta: -1) }
                .keyboardShortcut(.previousChangedFile)
                .disabled(!canActOnRepo)

            Divider()

            Button("Focus Commit Message") { launcher.activeRepoForMenuCommand?.requestFocusCommitMessage() }
                .disabled(!canActOnRepo)
            Button("Search Commits…") { launcher.activeRepoForMenuCommand?.requestSearchCommits() }
                .keyboardShortcut(.searchCommits)
                .disabled(!canActOnRepo)
            Button("Filter Sidebar…") { launcher.activeRepoForMenuCommand?.requestFocusSidebarFilter() }
                .keyboardShortcut(.filterSidebar)
                .disabled(!canActOnRepo)
            Button("Go to Parent Commit") { launcher.activeRepoForMenuCommand?.selectParentCommit() }
                .keyboardShortcut(.goToParentCommit)
                .disabled(!canActOnRepo)
            Button("Go to Child Commit") { launcher.activeRepoForMenuCommand?.selectChildCommit() }
                .keyboardShortcut(.goToChildCommit)
                .disabled(!canActOnRepo)

            Menu("Graph Highlighting") {
                ForEach(
                    [CommitGraphHighlighting.currentBranchAndSelectedCommits, .currentBranchOnly, .all],
                    id: \.self
                ) { mode in
                    Button(mode.title) {
                        launcher.activeRepoForMenuCommand?.graphHighlighting = mode
                    }
                }
            }
            .disabled(!canActOnRepo)

            HistoryOptionsMenu(repo: launcher.activeRepoForMenuCommand)
                .disabled(!canActOnRepo)

            Divider()
        }
        CommandMenu("Repository") {
            Button(launcher.activeRepoForMenuCommand?.savedFetch == nil ? "Fetch…" : "Fetch") { launcher.activeRepoForMenuCommand?.requestFetch() }
                .keyboardShortcut(.fetch)
                .disabled(!canActOnRepo || activeRepo.remotes.isEmpty)
            Button("Pull…") { launcher.activeRepoForMenuCommand?.requestPull() }
                .keyboardShortcut(.pull)
                .disabled(!canActOnRepo || activeRepo.remotes.isEmpty || activeRepo.currentBranch == nil)
            Button("Push…") { launcher.activeRepoForMenuCommand?.requestPush() }
                .keyboardShortcut(.push)
                .disabled(!canActOnRepo || activeRepo.remotes.isEmpty || !activeRepo.hasLocalBranches)

            Divider()

            Button("Commit with Auto-Stage") {
                if let repo = launcher.activeRepoForMenuCommand {
                    Task { await repo.commitFromShortcut(autoStage: true, push: false) }
                }
            }
            .keyboardShortcut(.commitWithAutoStage)
            .disabled(!canActOnRepo)
            Button("Commit and Push") {
                if let repo = launcher.activeRepoForMenuCommand {
                    Task { await repo.commitFromShortcut(autoStage: false, push: true) }
                }
            }
            .keyboardShortcut(.commitAndPush)
            .disabled(!canActOnRepo)

            Divider()

            Button("New Branch…") { launcher.activeRepoForMenuCommand?.requestNewBranch() }
                .keyboardShortcut(.newBranch)
                .disabled(!canActOnRepo)
            Button("Add Remote…") { launcher.activeRepoForMenuCommand?.requestAddRemote() }
                .disabled(!canActOnRepo)
            Button("Stash Changes…") { launcher.activeRepoForMenuCommand?.requestStash() }
                .keyboardShortcut(.stashChanges)
                .disabled(!canActOnRepo || activeRepo.localChanges.isEmpty)
            Button("Apply Patch…") { launcher.activeRepoForMenuCommand?.requestApplyPatch() }
                .disabled(!canActOnRepo)

            Menu("Git Flow") {
                if !activeRepo.gitFlow.isValid {
                    Button("Initialize Git Flow…") { launcher.activeRepoForMenuCommand?.requestGitFlowInit() }
                        .disabled(!canActOnRepo)
                } else {
                    Button("Start Feature…") { launcher.activeRepoForMenuCommand?.requestGitFlowStart(.feature) }
                        .disabled(!canActOnRepo)
                    Button("Start Release…") { launcher.activeRepoForMenuCommand?.requestGitFlowStart(.release) }
                        .disabled(!canActOnRepo)
                    Button("Start Hotfix…") { launcher.activeRepoForMenuCommand?.requestGitFlowStart(.hotfix) }
                        .disabled(!canActOnRepo)
                    if let current = activeRepo.currentBranch,
                       let flowType = activeRepo.gitFlow.branchType(for: current.name)
                    {
                        Divider()
                        Button("Finish \(flowType.title) \"\(current.name)\"…") {
                            launcher.activeRepoForMenuCommand?.requestGitFlowFinish(current, type: flowType)
                        }
                        .disabled(!canActOnRepo)
                    }
                }
            }
            .disabled(!canActOnRepo)

            Menu("Git LFS") {
                if activeRepo.isLFSEnabled {
                    Button("Track Pattern…") { launcher.activeRepoForMenuCommand?.requestLFSTrack() }
                        .disabled(!canActOnRepo)
                    Button("Locks…") { launcher.activeRepoForMenuCommand?.requestLFSLocks() }
                        .disabled(!canActOnRepo || activeRepo.remotes.isEmpty)
                    Divider()
                    Button("Fetch") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.runLFSAction { url, remote in try await LFSCommand.fetch(remote: remote, in: url) } }
                        }
                    }
                    .disabled(!canActOnRepo || activeRepo.remotes.isEmpty)
                    Button("Pull") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.runLFSAction { url, remote in try await LFSCommand.pull(remote: remote, in: url) } }
                        }
                    }
                    .disabled(!canActOnRepo || activeRepo.remotes.isEmpty)
                    Button("Push") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.runLFSAction { url, remote in try await LFSCommand.push(remote: remote, in: url) } }
                        }
                    }
                    .disabled(!canActOnRepo || activeRepo.remotes.isEmpty)
                    Divider()
                    Button("Prune") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.runLFSAction { url, _ in try await LFSCommand.prune(in: url) } }
                        }
                    }
                    .disabled(!canActOnRepo)
                    Divider()
                }
                Button("Install Hooks") {
                    if let repo = launcher.activeRepoForMenuCommand {
                        Task { await repo.installLFSHooks() }
                    }
                }
                .disabled(!canActOnRepo)
            }

            Divider()

            Button("Repository Settings…") { launcher.requestRepositorySettings() }
                .disabled(!canActOnRepo)
            Button("Custom Actions…") { launcher.activeRepoForMenuCommand?.requestCustomActions() }
                .disabled(!canActOnRepo)
            Button("Statistics") { launcher.activeRepoForMenuCommand?.requestStatistics() }
                .disabled(!canActOnRepo)
            Button("Reflog…") { launcher.activeRepoForMenuCommand?.requestReflog() }
                .disabled(!canActOnRepo)
            Button("Recover Lost Work…") { launcher.activeRepoForMenuCommand?.requestRecoverLostWork() }
                .keyboardShortcut(.recoverLostWork)
                .disabled(!canActOnRepo)

            Menu("Bisect") {
                if activeRepo.bisectState == nil {
                    Button("Start Bisect") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.startBisect() }
                        }
                    }
                    .disabled(!canActOnRepo)
                } else {
                    Button("Mark Good") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.bisectGood() }
                        }
                    }
                    .disabled(!canActOnRepo)
                    Button("Mark Bad") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.bisectBad() }
                        }
                    }
                    .disabled(!canActOnRepo)
                    Button("Skip") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.bisectSkip() }
                        }
                    }
                    .disabled(!canActOnRepo)
                    Divider()
                    Button("Reset Bisect") {
                        if let repo = launcher.activeRepoForMenuCommand {
                            Task { await repo.bisectReset() }
                        }
                    }
                    .disabled(!canActOnRepo)
                }
            }
            .disabled(!canActOnRepo)
            Button("Assume-Unchanged Files…") { launcher.activeRepoForMenuCommand?.requestAssumeUnchanged() }
                .disabled(!canActOnRepo)
            Button("Cleanup (GC)…") { launcher.activeRepoForMenuCommand?.requestCleanup() }
                .disabled(!canActOnRepo)
            Button("Command Log") { launcher.activeRepoForMenuCommand?.requestCommandLog() }
                .disabled(!canActOnRepo)
            Button("Show in Finder") {
                if let url = launcher.activeRepoForMenuCommand?.url { NSWorkspace.shared.open(url) }
            }
            .keyboardShortcut(.showInFinder)
            .disabled(!canActOnRepo)
            Button("Open in Terminal") {
                if let url = launcher.activeRepoForMenuCommand?.url { AppSettings.shared.openInTerminal(url) }
            }
            .keyboardShortcut(.openInTerminal)
            .disabled(!canActOnRepo)
            Button(AppSettings.shared.value.editor.isEmpty ? "Open in Editor" : "Open in \(AppSettings.shared.value.editor)") {
                if let url = launcher.activeRepoForMenuCommand?.url { AppSettings.shared.openInEditor(url) }
            }
            .disabled(!canActOnRepo || AppSettings.shared.value.editor.isEmpty)
            Button("Reload") {
                if let repo = launcher.activeRepoForMenuCommand {
                    Task { await repo.reload() }
                }
            }
            .keyboardShortcut(.reload)
            .disabled(!canActOnRepo)
        }
    }
}
