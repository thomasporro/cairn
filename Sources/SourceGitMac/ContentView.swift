import AppKit
import GitCore
import SwiftUI

/// The main window: the active tab's page, with the tab strip under the toolbar when 2+ tabs are open.
struct LauncherView: View {
    var launcher: LauncherModel

    var body: some View {
        ContentView(model: launcher.active, launcher: launcher)
            .id(launcher.active.id)
            .background(RepoTabBarAccessory(launcher: launcher))
        .focusedSceneValue(\.closeTabAction) { launcher.closeActive() }
        .focusedSceneValue(\.commandPaletteAction) {
            if launcher.active.activeSheet == nil { launcher.sheet = .palette }
        }
        .focusedSceneValue(\.cloneAction) {
            if launcher.active.activeSheet == nil { launcher.sheet = .clone() }
        }
        .sheet(item: Bindable(launcher).sheet, onDismiss: {
            let action = launcher.pendingPaletteAction
            launcher.pendingPaletteAction = nil
            action?()
        }) { sheet in
            switch sheet {
            case .palette: CommandPaletteView(launcher: launcher)
            case .clone(let url, let start): CloneSheet(launcher: launcher, url: url, startImmediately: start)
            case .initRepo(let url, let reason): InitSheet(launcher: launcher, folder: url, reason: reason)
            }
        }
    }
}

extension RepoModel: Identifiable {}

struct ContentView: View {
    @Bindable var model: RepoModel
    var launcher: LauncherModel
    @State private var importing = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        rootContent
            .frame(
                minWidth: Layout.windowMinWidth,
                idealWidth: Layout.windowDefaultWidth,
                minHeight: Layout.windowMinHeight,
                idealHeight: Layout.windowDefaultHeight
            )
            .modifier(ViewCommandsBridge(model: model, importing: $importing))
            .modifier(RepoCommandsBridge(model: model))
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    Task { await launcher.openOrInit(url) }
                }
            }
            .task(id: model.historyKey) { await model.reload() }
            .task(id: model.selectedCommit) { await model.loadFiles() }
            .onAppear {
                Snapshot.runIfRequested(launcher: launcher, openSettings: openSettings)
            }
    }

    @ViewBuilder
    private var rootContent: some View {
        if model.url == nil {
            WelcomeView(
                model: model,
                onOpenRepository: { entry in
                    launcher.open(entry.url)
                },
                onPickRepository: {
                    importing = true
                },
                onClone: {
                    launcher.sheet = .clone()
                }
            )
        } else {
            repositoryView
        }
    }

    private var repositoryView: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } content: {
            if model.sidebarSelection == .localChanges {
                LocalChangesView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.localChangesMin, ideal: Layout.localChangesIdeal)
            } else if model.sidebarSelection == .stashes {
                StashesView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.localChangesMin, ideal: Layout.localChangesIdeal)
            } else {
                HistoryView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.historyMin, ideal: Layout.historyIdeal)
            }
        } detail: {
            if model.sidebarSelection == .localChanges {
                if let conflict = model.activeConflictedChange {
                    ConflictDetailView(model: model, change: conflict)
                        .navigationSplitViewColumnWidth(min: Layout.detailMin, ideal: Layout.detailIdeal)
                } else {
                    DiffView(
                        target: model.activeLocalDiffTarget,
                        repoURL: model.url,
                        sideBySide: $model.diffSideBySide,
                        onWorkingCopyChanged: {
                            Task { await model.loadLocalChanges() }
                        }
                    )
                    .navigationSplitViewColumnWidth(min: Layout.detailMin, ideal: Layout.detailIdeal)
                }
            } else if model.sidebarSelection == .stashes {
                DiffView(target: model.activeStashDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide)
                    .navigationSplitViewColumnWidth(min: Layout.detailMin, ideal: Layout.detailIdeal)
            } else {
                CommitDetailView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.detailMin, ideal: Layout.detailIdeal)
            }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "SourceGit")
        .noInitialFocus()
        .toolbar {
            ToolbarItemGroup {
                Button("Repositories", systemImage: "house") { launcher.showWelcome() }
                    .help("Show Welcome Page")
                Button("Open Repository…", systemImage: "folder") { importing = true }
                    .help("Open Repository… (⌘L)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button("Fetch", systemImage: "arrow.down.circle") {
                    if NSEvent.modifierFlags.contains(.option) {
                        Task { await model.quickFetch() }
                    } else {
                        model.activeSheet = .fetch
                    }
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.isQuickFetching)
                .help("Fetch changes from remotes (⌘↓)")
                Button("Pull", systemImage: "arrow.down.to.line") {
                    model.activeSheet = .pull
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.currentBranch == nil)
                .help("Pull changes from upstream (⌘⇧↓)")
                Button("Push", systemImage: "arrow.up.to.line") {
                    model.activeSheet = .push
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.branches.filter({ !$0.isRemote }).isEmpty)
                .help("Push commits to remote (⌘⇧↑)")
                Button("Stash", systemImage: "tray.and.arrow.down") {
                    model.activeSheet = .stash(nil)
                }
                .disabled(model.url == nil || model.localChanges.isEmpty)
                .help("Stash local changes (⌘⇧S)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Menu("Open In", systemImage: "arrow.up.forward.app") {
                    Button("Finder", systemImage: "folder") {
                        if let url = model.url { NSWorkspace.shared.open(url) }
                    }
                    Button(AppSettings.shared.value.terminal, systemImage: "terminal") {
                        if let url = model.url { AppSettings.shared.openInTerminal(url) }
                    }
                    if !AppSettings.shared.value.editor.isEmpty {
                        Button(AppSettings.shared.value.editor, systemImage: "chevron.left.forwardslash.chevron.right") {
                            if let url = model.url { AppSettings.shared.openInEditor(url) }
                        }
                    }
                    Divider()
                    SettingsLink { Text("Choose Terminal and Editor…") }
                }
                .disabled(model.url == nil)
                .help("Open the repository in Finder, Terminal, or your editor (⌃`)")
                Button("Reload", systemImage: "arrow.clockwise") { Task { await model.reload() } }
                    .disabled(model.url == nil)
                    .help("Reload repository")
            }
        }
        .sheet(item: $model.activeSheet) { sheet in
            RepoSheetContent(sheet: sheet, model: model)
        }
    }
}

private struct ViewCommandsBridge: ViewModifier {
    var model: RepoModel
    @Binding var importing: Bool

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.openRepositoryAction) {
                importing = true
            }
            .focusedSceneValue(\.showLocalChangesAction) {
                if model.url != nil { model.sidebarSelection = .localChanges }
            }
            .focusedSceneValue(\.showHistoryAction) {
                if model.url != nil { model.sidebarSelection = .allBranches }
            }
            .focusedSceneValue(\.showStashesAction) {
                if model.url != nil { model.sidebarSelection = .stashes }
            }
            .focusedSceneValue(\.focusCommitMessageAction) {
                if model.url != nil {
                    model.sidebarSelection = .localChanges
                    model.focusCommitMessageToken += 1
                }
            }
            .focusedSceneValue(\.searchCommitsAction) {
                if model.url != nil {
                    model.openCommitSearch()
                }
            }
    }
}

private struct RepoCommandsBridge: ViewModifier {
    var model: RepoModel

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.fetchAction) {
                if model.url != nil, !model.remotes.isEmpty {
                    model.activeSheet = .fetch
                }
            }
            .focusedSceneValue(\.pullAction) {
                if model.url != nil, !model.remotes.isEmpty, model.currentBranch != nil {
                    model.activeSheet = .pull
                }
            }
            .focusedSceneValue(\.pushAction) {
                if model.url != nil, !model.remotes.isEmpty, !model.branches.filter({ !$0.isRemote }).isEmpty {
                    model.activeSheet = .push
                }
            }
            .focusedSceneValue(\.newBranchAction) {
                if model.url != nil {
                    model.requestCreateBranchFromHead()
                }
            }
            .focusedSceneValue(\.addRemoteAction) {
                if model.url != nil {
                    model.activeSheet = .addRemote
                }
            }
            .focusedSceneValue(\.stashAction) {
                if model.url != nil, !model.localChanges.isEmpty {
                    model.activeSheet = .stash(nil)
                }
            }
    }
}
