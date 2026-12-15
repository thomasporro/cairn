import AppKit
import GitCore
import SwiftUI

/// The main window: the active tab's page, with the tab strip under the toolbar when 2+ tabs are open.
struct LauncherView: View {
    var launcher: LauncherModel
    @State private var isDroppingFolder = false

    var body: some View {
        ContentView(model: launcher.active, launcher: launcher)
            .tint(launcher.activeWorkspaceTint)
            .background(RepoTabBarAccessory(launcher: launcher))
            .overlay {
                if isDroppingFolder {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Palette.accent, lineWidth: 2)
                        .padding(Space.xs)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let folders = urls.filter { url in
                    var isDir: ObjCBool = false
                    return url.isFileURL
                        && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                        && isDir.boolValue
                }
                guard !folders.isEmpty else { return false }
                Task {
                    for folder in folders {
                        await launcher.openOrInit(folder)
                    }
                }
                return true
            } isTargeted: { targeted in
                isDroppingFolder = targeted
            }
            .fileImporter(isPresented: Bindable(launcher).isImportingRepository, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    Task { await launcher.openOrInit(url) }
                }
            }
            .sheet(item: Bindable(launcher).sheet, onDismiss: {
            let action = launcher.pendingPaletteAction
            launcher.pendingPaletteAction = nil
            action?()
        }) { sheet in
            switch sheet {
            case .palette: CommandPaletteView(launcher: launcher)
            case .workspaces: WorkspaceSheet(launcher: launcher)
            case .clone(let url, let start): CloneSheet(launcher: launcher, url: url, startImmediately: start)
            case .initRepo(let url, let reason): InitSheet(launcher: launcher, folder: url, reason: reason)
            case .trustRepo(let url, let safeDirectory, let reason):
                TrustRepositorySheet(launcher: launcher, folder: url, safeDirectory: safeDirectory, reason: reason)
            }
        }
    }
}

extension RepoModel: Identifiable {}

struct ContentView: View {
    @Bindable var model: RepoModel
    var launcher: LauncherModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage("historyVerticalSplit") private var historyVerticalSplit = true

    var body: some View {
        rootContent
            .frame(
                minWidth: Layout.windowMinWidth,
                idealWidth: Layout.windowDefaultWidth,
                minHeight: Layout.windowMinHeight,
                idealHeight: Layout.windowDefaultHeight
            )
            .task(id: model.historyKey) { await model.loadIfNeeded() }
            .task(id: model.selectedCommitKey) { await model.loadFilesIfNeeded() }
            .onAppear {
                Snapshot.runIfRequested(launcher: launcher, openSettings: openSettings)
                DebugBridge.startIfRequested(launcher: launcher, openSettings: openSettings)
            }
    }

    @ViewBuilder
    private var rootContent: some View {
        if model.url == nil {
            WelcomeView(
                model: model,
                focusFilterToken: launcher.focusWelcomeFilterToken,
                onOpenRepository: { entry in
                    launcher.open(entry.url)
                },
                onPickRepository: {
                    launcher.requestOpenRepository()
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
        } detail: {
            if model.sidebarSelection == .localChanges {
                HSplitView {
                    LocalChangesView(model: model)
                        .frame(minWidth: Layout.localChangesMin, idealWidth: Layout.localChangesIdeal)
                    if let conflict = model.activeConflictedChange {
                        ConflictDetailView(model: model, change: conflict)
                            .frame(minWidth: Layout.detailMin, maxWidth: .infinity)
                    } else {
                        DiffView(
                            target: model.activeLocalDiffTarget,
                            repoURL: model.url,
                            sideBySide: $model.diffSideBySide,
                            findModel: model,
                            onWorkingCopyChanged: {
                                Task { await model.loadLocalChanges() }
                            }
                        )
                        .frame(minWidth: Layout.detailMin, maxWidth: .infinity)
                    }
                }
            } else if model.sidebarSelection == .stashes {
                HSplitView {
                    StashesView(model: model)
                        .frame(minWidth: Layout.localChangesMin, idealWidth: Layout.localChangesIdeal)
                    DiffView(target: model.activeStashDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide, findModel: model)
                        .frame(minWidth: Layout.detailMin, maxWidth: .infinity)
                }
            } else if historyVerticalSplit {
                VSplitView {
                    HistoryView(model: model)
                        .frame(
                            minWidth: Layout.historyMin,
                            maxWidth: .infinity,
                            minHeight: Layout.historySplitTopMin,
                            idealHeight: Layout.historySplitTopIdeal,
                            maxHeight: .infinity
                        )
                    CommitDetailView(model: model, isVerticalSplit: $historyVerticalSplit)
                        .frame(
                            minWidth: Layout.detailMin,
                            maxWidth: .infinity,
                            minHeight: Layout.historySplitBottomMin,
                            idealHeight: Layout.historySplitBottomIdeal,
                            maxHeight: .infinity
                        )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    HistoryView(model: model)
                        .frame(minWidth: Layout.historyMin, idealWidth: Layout.historyIdeal, maxWidth: .infinity)
                    CommitDetailView(model: model, isVerticalSplit: $historyVerticalSplit)
                        .frame(minWidth: Layout.detailMin, idealWidth: Layout.detailIdeal, maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "Cairn")
        .navigationSubtitle(model.currentBranch?.name ?? "")
        .environment(\.avatarHostingContext, model.primaryHostingContext)
        .environment(\.avatarRepoDirectory, model.url)
        .noInitialFocus()
        .toolbar {
            ToolbarItemGroup {
                Button("Repositories", systemImage: "house") { launcher.showWelcome() }
                    .help("Show Welcome Page")
                Button("Open Repository…", systemImage: "folder") { launcher.requestOpenRepository() }
                    .help("Open Repository… (⌘L)")
                Menu {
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
                } label: {
                    HStack(spacing: Space.xs) {
                        Circle()
                            .fill(launcher.accentColor(for: launcher.activeWorkspace))
                            .frame(width: Space.sm, height: Space.sm)
                        Text(launcher.activeWorkspace.name)
                            .lineLimit(1)
                    }
                }
                .help("Switch workspace or configure workspaces (⌘⌥P)")
                .accessibilityLabel("Workspace: \(launcher.activeWorkspace.name)")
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
                Menu("Graph Highlighting", systemImage: "point.3.connected.trianglepath.dotted") {
                    ForEach(
                        [CommitGraphHighlighting.currentBranchAndSelectedCommits, .currentBranchOnly, .all],
                        id: \.self
                    ) { mode in
                        Button {
                            model.graphHighlighting = mode
                        } label: {
                            if model.graphHighlighting == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                }
                .disabled(model.url == nil)
                .help("Highlight commits in graph (\(model.graphHighlighting.title))")
                Button("Search", systemImage: "magnifyingglass") {
                    launcher.requestFind()
                }
                .disabled(model.url == nil)
                .help("Search in the current view (⌘F)")
                Button("Command Palette", systemImage: "command") {
                    launcher.requestCommandPalette()
                }
                .help("Open Command Palette (⌘K)")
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
