import AppKit
import GitCore
import SwiftUI

/// The main window: the active tab's page, with the tab strip under the toolbar when 2+ tabs are open.
/// With no repository open the welcome window shows instead, like Xcode's (`CairnMacApp`).
struct LauncherView: View {
    var launcher: LauncherModel
    /// Which of the two windows this is.
    let isWelcomeWindow: Bool
    @State private var isDroppingFolder = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    /// The other window is hidden, not closed, and SwiftUI keeps a hidden window up to date: it must stay
    /// empty, or every repository is drawn, loaded and fetched twice.
    private var isShown: Bool { (launcher.active.url == nil) == isWelcomeWindow }

    var body: some View {
        Group {
            if isShown {
                ContentView(model: launcher.active, launcher: launcher)
            } else {
                Color.clear.frame(
                    minWidth: isWelcomeWindow ? Layout.wideSheetWidth : Layout.windowMinWidth,
                    minHeight: Layout.windowMinHeight
                )
            }
        }
        .onAppear {
            launcher.openWindowWithID = { openWindow(id: $0) }
            launcher.openSettingsWindow = { openSettings() }
            launcher.watchWindows()
            Snapshot.runIfRequested(launcher: launcher, openSettings: openSettings)
            DebugBridge.startIfRequested(launcher: launcher, openSettings: openSettings)
        }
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
        .fileImporter(
            isPresented: isShown ? Bindable(launcher).isImportingRepository : .constant(false),
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                Task { await launcher.openOrInit(url) }
            }
        }
        .sheet(item: isShown ? Bindable(launcher).sheet : .constant(nil), onDismiss: {
            let action = launcher.pendingPaletteAction
            launcher.pendingPaletteAction = nil
            action?()
        }) { sheet in
            switch sheet {
            case .palette(let step): CommandPaletteView(launcher: launcher, step: step)
            case .workspaces: WorkspaceSheet(launcher: launcher)
            case .newTab: NewTabSheet(launcher: launcher)
            case .clone(let url, let start): CloneSheet(launcher: launcher, url: url, startImmediately: start)
            case .initRepo(let url, let reason): InitSheet(launcher: launcher, folder: url, reason: reason)
            case .trustRepo(let url, let safeDirectory, let reason):
                TrustRepositorySheet(launcher: launcher, folder: url, safeDirectory: safeDirectory, reason: reason)
            }
        }
        // Last, so the sheets have it too.
        .environment(launcher)
    }
}

extension RepoModel: Identifiable {}

struct ContentView: View {
    @Bindable var model: RepoModel
    var launcher: LauncherModel

    var body: some View {
        rootContent
            .task(id: model.historyKey) { await model.loadIfNeeded() }
            .task(id: model.selectedCommitKey) { await model.loadFilesIfNeeded() }
            .task(id: model.id) { await model.whileOnScreen() }
            .modifier(PullRequestRefresher(model: model))
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshAfterFileEvents()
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
                .frame(
                    minWidth: Layout.windowMinWidth,
                    idealWidth: Layout.windowDefaultWidth,
                    minHeight: Layout.windowMinHeight,
                    idealHeight: Layout.windowDefaultHeight
                )
        }
    }

    private var fetchHelp: String {
        let action = model.hasCommitsToFetch ? "New commits on the remote: click to fetch them" : "Fetch changes from remotes (⌘↓)"
        return model.savedFetch == nil ? action : action + ". Option-click to change the options"
    }

    private var repositoryView: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            RecentPanes(active: model, open: launcher.pages) { RepositoryPane(model: $0) }
            // HSplitView draws its divider up behind the title bar, cutting through the toolbar and repository tabs.
            // Cover it there: `.clipped()` would drop the safe area and slide the panes under the sidebar.
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: 0)
                    .background(Surface.titleBar, ignoresSafeAreaEdges: .top)
                    .accessibilityHidden(true)
            }
            .toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItemGroup {
                    Button {
                        let isOptionDown = NSEvent.modifierFlags.contains(.option)
                        if model.savedFetch != nil {
                            // Option does the opposite of a click: here it is the way back to the sheet.
                            if isOptionDown { model.activeSheet = .fetch } else { model.requestFetch() }
                        } else if isOptionDown || model.hasCommitsToFetch {
                            Task { await model.quickFetch() }
                        } else {
                            model.activeSheet = .fetch
                        }
                    } label: {
                        FetchLabel(
                            isFetching: model.isQuickFetching,
                            isDone: model.showsFetchCheckmark,
                            hasNewCommits: model.hasCommitsToFetch
                        )
                    }
                    .disabled(model.url == nil || model.remotes.isEmpty || model.isQuickFetching)
                    .toolbarSystemSize()
                    .help(fetchHelp)
                    Button {
                        model.activeSheet = .pull
                    } label: {
                        SyncLabel(title: "Pull", symbol: "arrow.down.to.line", count: model.currentBranch?.behind ?? 0)
                    }
                    .disabled(model.url == nil || model.remotes.isEmpty || model.currentBranch == nil)
                    .toolbarSystemSize()
                    .help("Pull changes from upstream (⌘⇧↓)")
                    Button {
                        model.activeSheet = .push
                    } label: {
                        SyncLabel(title: "Push", symbol: "arrow.up.to.line", count: model.currentBranch?.ahead ?? 0)
                    }
                    .disabled(model.url == nil || model.remotes.isEmpty || model.branches.filter({ !$0.isRemote }).isEmpty)
                    .toolbarSystemSize()
                    .help("Push commits to remote (⌘⇧↑)")
                    Button("Stash", systemImage: "tray.and.arrow.down") {
                        model.activeSheet = .stash(nil)
                    }
                    .disabled(model.url == nil || model.localChanges.isEmpty)
                    .toolbarSystemSize()
                    .help("Stash local changes (⌘⇧S)")
                }
                ToolbarSpacer(.fixed)
                ToolbarItemGroup {
                    if model.isShowingHistory {
                        Toggle(
                            "Focus on Current Branch",
                            systemImage: "scope",
                            isOn: Binding(
                                get: { model.uiState.historyOptions.focusOnCurrentBranch },
                                set: { model.setHistoryOption(\.focusOnCurrentBranch, $0) }
                            )
                        )
                        .toolbarSystemSize()
                        .help(
                            model.uiState.historyOptions.focusOnCurrentBranch
                                ? "Show all branches and tags in History"
                                : "Show only the current branch and its upstream in History"
                        )
                        Toggle(
                            "Highlight Current Branch",
                            systemImage: "point.3.connected.trianglepath.dotted",
                            isOn: Binding(
                                get: { model.isGraphHighlightingActive },
                                set: { _ in model.toggleGraphHighlighting() }
                            )
                        )
                        .toolbarSystemSize()
                        .help(
                            model.isGraphHighlightingActive
                                ? "Highlight Current Branch: On (\(model.graphHighlighting.title)) — click to show all commits equally"
                                : "Highlight Current Branch: Off — click to dim commits outside the current branch"
                        )
                    }
                    if model.isShowingHistory {
                        Toggle(
                            "Search",
                            systemImage: "magnifyingglass",
                            isOn: Binding(
                                get: { model.isSearchingCommits },
                                set: { _ in model.toggleCommitSearch() }
                            )
                        )
                        .disabled(model.url == nil)
                        .toolbarSystemSize()
                        .help(model.isSearchingCommits ? "Hide commit search (Esc)" : "Search commits in History (⌘F)")
                    } else {
                        Button("Search", systemImage: "magnifyingglass") {
                            launcher.requestFind()
                        }
                        .disabled(model.url == nil)
                        .toolbarSystemSize()
                        .help("Search in the current view (⌘F)")
                    }
                }
                ToolbarSpacer(.fixed)
                ToolbarItem {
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
                        Button("Reload Repository", systemImage: "arrow.clockwise") {
                            Task { await model.reload() }
                        }
                        SettingsLink { Text("Choose Terminal and Editor…") }
                    }
                    .disabled(model.url == nil)
                    .toolbarSystemSize()
                    .help("Open the repository in Finder, Terminal, or your editor (\(KeyLayout.label("`", .control)))")
                }
            }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "Cairn")
        .navigationSubtitle(model.headSubtitle)
        .environment(\.avatarHostingContext, model.primaryHostingContext)
        .environment(\.avatarRepoDirectory, model.url)
        .noInitialFocus()
        .sheet(item: $model.activeSheet) { sheet in
            RepoSheetContent(sheet: sheet, model: model)
        }
        .onReceive(NotificationCenter.default.publisher(for: RecoveryStore.didSave)) { note in
            if let snapshot = note.object as? RecoverySnapshot { model.recoverySnapshotSaved(snapshot) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !model.toasts.isEmpty {
                ToastOverlayView(toasts: model.toasts, onAction: performToastAction) { id in
                    model.dismissToast(id)
                }
                .gridArea("toastOverlay", inset: Space.lg)
            }
        }
    }
}

extension ContentView {
    private func performToastAction(_ action: ToastAction) {
        guard case .editAccount(let account, let isNew, _) = action else { return model.performToastAction(action) }
        launcher.editAccount(isNew ? AccountEditor(existing: nil, draft: account) : AccountEditor(existing: account))
    }
}

/// What the sidebar selection shows: a page of its own, or History with the commit under or beside it.
private struct RepositoryPane: View {
    @Bindable var model: RepoModel
    @AppStorage("historyVerticalSplit") private var historyVerticalSplit = true

    var body: some View {
        Group {
            if model.page == .localChanges {
            HSplitView {
                LocalChangesView(model: model)
                    .frame(minWidth: Layout.localChangesMin, idealWidth: Layout.localChangesIdeal)
                    .background(SplitPaneWidth(name: "localChanges", ideal: Layout.localChangesIdeal))
                // One pane for both, so the divider stays put when a conflicted file is selected.
                VStack(spacing: 0) {
                    if let conflict = model.activeConflictedChange {
                        ConflictDetailView(model: model, change: conflict)
                    } else {
                        DiffView(
                            target: model.activeLocalDiffTarget,
                            repoURL: model.url,
                            sideBySide: $model.diffSideBySide,
                            findModel: model,
                            onWorkingCopyChanged: {
                                Task { await model.loadLocalChanges() }
                            },
                            selectedFileCount: model.selectedUnstaged.count + model.selectedStaged.count
                        )
                    }
                }
                .frame(minWidth: Layout.detailMin, maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if model.page == .statistics {
            StatisticsView(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let page = model.openPullRequestPage {
            PullRequestView(page: page, model: model)
                .id(ObjectIdentifier(page))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.page == .stashes {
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
    }
}

/// Pull and Push in the toolbar: the icon, plus the number of commits when there are any.
private struct SyncLabel: View {
    let title: String
    let symbol: String
    let count: Int

    var body: some View {
        if count > 0 {
            // Toolbars hide label titles unless the style asks for them.
            Label("\(count)", systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .labelIconToTitleSpacing(Space.xs)
                .monospacedDigit()
                .accessibilityLabel("\(title), \(count) \(count == 1 ? "commit" : "commits")")
        } else {
            Label(title, systemImage: symbol)
        }
    }
}

/// Fetch in the toolbar: a dot when there is something new, a spinner while it runs, then a checkmark for a moment.
private struct FetchLabel: View {
    let isFetching: Bool
    let isDone: Bool
    let hasNewCommits: Bool

    var body: some View {
        Label {
            Text(isFetching ? "Fetching" : isDone ? "Fetched" : hasNewCommits ? "Fetch, new commits available" : "Fetch")
        } icon: {
            Image(systemName: isDone && !isFetching ? "checkmark.circle" : "arrow.down.circle")
                .opacity(isFetching ? 0 : 1)
                .overlay {
                    if isFetching { ProgressView().controlSize(.small) }
                }
                .overlay(alignment: .topTrailing) {
                    if hasNewCommits, !isFetching, !isDone {
                        Circle()
                            .fill(Palette.accent)
                            .frame(width: Space.sm, height: Space.sm)
                            .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                            .alignmentGuide(.trailing) { $0[HorizontalAlignment.center] }
                    }
                }
        }
    }
}
