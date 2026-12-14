import AppKit
import GitCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: RepoModel
    @State private var importing = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if model.url == nil {
                WelcomeView(
                    entries: model.recentRepositories,
                    onOpenRepository: { entry in
                        model.openRepository(entry.url)
                    },
                    onPickRepository: {
                        importing = true
                    },
                    onRemove: { entry in
                        model.removeRecentRepository(entry)
                    }
                )
            } else {
                repositoryView
            }
        }
        .frame(
            minWidth: Layout.windowMinWidth,
            idealWidth: Layout.windowDefaultWidth,
            minHeight: Layout.windowMinHeight,
            idealHeight: Layout.windowDefaultHeight
        )
        .focusedSceneValue(\.openRepositoryAction) {
            importing = true
        }
        .focusedSceneValue(\.showLocalChangesAction) {
            if model.url != nil { model.sidebarSelection = .localChanges }
        }
        .focusedSceneValue(\.showHistoryAction) {
            if model.url != nil { model.sidebarSelection = .allBranches }
        }
        .focusedSceneValue(\.focusCommitMessageAction) {
            if model.url != nil {
                model.sidebarSelection = .localChanges
                model.focusCommitMessageToken += 1
            }
        }
        .focusedSceneValue(\.fetchAction) {
            if model.url != nil, !model.remotes.isEmpty {
                model.showFetchSheet = true
            }
        }
        .focusedSceneValue(\.pullAction) {
            if model.url != nil, !model.remotes.isEmpty, model.currentBranch != nil {
                model.showPullSheet = true
            }
        }
        .focusedSceneValue(\.pushAction) {
            if model.url != nil, !model.remotes.isEmpty, !model.branches.filter({ !$0.isRemote }).isEmpty {
                model.showPushSheet = true
            }
        }
        .focusedSceneValue(\.newBranchAction) {
            if model.url != nil {
                model.requestCreateBranchFromHead()
            }
        }
        .focusedSceneValue(\.searchCommitsAction) {
            if model.url != nil {
                model.openCommitSearch()
            }
        }
        .focusedSceneValue(\.addRemoteAction) {
            if model.url != nil {
                model.showAddRemoteSheet = true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                model.openRepository(url)
            }
        }
        .task(id: model.historyKey) { await model.reload() }
        .task(id: model.selectedCommit) { await model.loadFiles() }
        .onAppear {
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
        }
    }

    private var repositoryView: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } content: {
            if model.sidebarSelection == .localChanges {
                LocalChangesView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.localChangesMin, ideal: Layout.localChangesIdeal)
            } else {
                HistoryView(model: model)
                    .navigationSplitViewColumnWidth(min: Layout.historyMin, ideal: Layout.historyIdeal)
            }
        } detail: {
            if model.sidebarSelection == .localChanges {
                DiffView(target: model.activeLocalDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide)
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
                Button("Repositories", systemImage: "house") { model.closeRepository() }
                    .help("Show Welcome Page")
                Button("Open Repository…", systemImage: "folder") { importing = true }
                    .help("Open Repository… (⌘⇧O)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button("Fetch", systemImage: "arrow.down.circle") {
                    if NSEvent.modifierFlags.contains(.option) {
                        Task { await model.quickFetch() }
                    } else {
                        model.showFetchSheet = true
                    }
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.isQuickFetching)
                .help("Fetch changes from remotes (⌘⇧F)")
                Button("Pull", systemImage: "arrow.down.to.line") {
                    model.showPullSheet = true
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.currentBranch == nil)
                .help("Pull changes from upstream (⌘⇧L)")
                Button("Push", systemImage: "arrow.up.to.line") {
                    model.showPushSheet = true
                }
                .disabled(model.url == nil || model.remotes.isEmpty || model.branches.filter({ !$0.isRemote }).isEmpty)
                .help("Push commits to remote (⌘⇧P)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button("Reload", systemImage: "arrow.clockwise") { Task { await model.reload() } }
                    .disabled(model.url == nil)
                    .help("Reload repository")
            }
        }
        .sheet(item: $model.pendingCheckoutBranch) { branch in
            CheckoutSheet(model: model, branch: branch) {
                model.pendingCheckoutBranch = nil
            }
        }
        .sheet(item: $model.pendingCreateBranchBase) { base in
            CreateBranchSheet(model: model, base: base) {
                model.pendingCreateBranchBase = nil
            }
        }
        .sheet(item: $model.pendingRenameBranch) { branch in
            RenameBranchSheet(model: model, branch: branch) {
                model.pendingRenameBranch = nil
            }
        }
        .sheet(item: $model.pendingSetUpstreamBranch) { branch in
            SetUpstreamSheet(model: model, localBranch: branch) {
                model.pendingSetUpstreamBranch = nil
            }
        }
        .sheet(item: $model.pendingDeleteBranches) { request in
            DeleteBranchesSheet(model: model, request: request) {
                model.pendingDeleteBranches = nil
            }
        }
        .sheet(item: $model.pendingCreateTagCommit) { commit in
            CreateTagSheet(model: model, commit: commit) {
                model.pendingCreateTagCommit = nil
            }
        }
        .sheet(item: $model.pendingPushTag) { tag in
            PushTagSheet(model: model, tag: tag) {
                model.pendingPushTag = nil
            }
        }
        .sheet(item: $model.pendingDeleteTag) { tag in
            DeleteTagSheet(model: model, tag: tag) {
                model.pendingDeleteTag = nil
            }
        }
        .sheet(item: $model.pendingMergeBranch) { branch in
            MergeSheet(model: model, sourceBranch: branch) {
                model.pendingMergeBranch = nil
            }
        }
        .sheet(isPresented: $model.showAddRemoteSheet) {
            AddRemoteSheet(model: model) {
                model.showAddRemoteSheet = false
            }
        }
        .sheet(item: $model.pendingEditRemote) { remote in
            EditRemoteSheet(model: model, remote: remote) {
                model.pendingEditRemote = nil
            }
        }
        .sheet(item: $model.pendingDeleteRemote) { remote in
            DeleteRemoteSheet(model: model, remote: remote) {
                model.pendingDeleteRemote = nil
            }
        }
        .sheet(isPresented: $model.showFetchSheet) {
            FetchSheet(model: model) {
                model.showFetchSheet = false
            }
        }
        .sheet(isPresented: $model.showPullSheet) {
            PullSheet(model: model) {
                model.showPullSheet = false
            }
        }
        .sheet(isPresented: $model.showPushSheet) {
            PushSheet(
                model: model,
                onDismiss: { model.showPushSheet = false },
                onSwitchToPull: {
                    model.showPushSheet = false
                    model.showPullSheet = true
                }
            )
        }
    }
}
