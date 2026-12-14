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
            List(selection: $model.sidebarSelection) {
                Section("Workspace") {
                    HStack(spacing: Space.sm) {
                        Label("Local Changes", systemImage: "square.and.pencil")
                        Spacer()
                        if !model.localChanges.isEmpty {
                            Text("\(model.localChanges.count)")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, 1)
                                .background(Surface.countFill, in: Capsule())
                        }
                    }
                    .tag(SidebarSelection.localChanges as SidebarSelection?)

                    Label("History", systemImage: "square.stack.3d.up")
                        .tag(SidebarSelection.allBranches as SidebarSelection?)
                }

                Section("Local") {
                    ForEach(model.branches.filter { !$0.isRemote }) { b in
                        HStack(spacing: Space.xs) {
                            Label(b.name, systemImage: b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
                                .fontWeight(b.isCurrent ? .semibold : .regular)
                            Spacer()
                            if b.ahead > 0 || b.behind > 0 {
                                HStack(spacing: Space.xs) {
                                    if b.ahead > 0 {
                                        Text("↑\(b.ahead)")
                                    }
                                    if b.behind > 0 {
                                        Text("↓\(b.behind)")
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            model.requestCheckout(b)
                        }
                        .contextMenu {
                            if !b.isCurrent {
                                Button(model.localChanges.isEmpty ? "Checkout" : "Checkout…") {
                                    model.requestCheckout(b)
                                }
                            }
                            Button("New Branch…") {
                                model.pendingCreateBranchBase = .branch(b)
                            }
                            Button("Rename…") {
                                model.pendingRenameBranch = b
                            }
                            Divider()
                            if !b.isCurrent {
                                Button("Delete…", role: .destructive) {
                                    model.pendingDeleteBranches = DeleteBranchesRequest(branches: [b], allowMultiSelect: false)
                                }
                            }
                            if model.branches.filter({ !$0.isCurrent }).count > 1 {
                                Button("Delete Multiple Branches…", role: .destructive) {
                                    model.pendingDeleteBranches = DeleteBranchesRequest(branches: b.isCurrent ? [] : [b], allowMultiSelect: true)
                                }
                            }
                        }
                        .tag(SidebarSelection.branch(b.id) as SidebarSelection?)
                    }
                }
                Section("Remote") {
                    ForEach(model.branches.filter(\.isRemote)) { b in
                        Label(b.name, systemImage: "network")
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                model.requestCheckout(b)
                            }
                            .contextMenu {
                                Button("Checkout…") {
                                    model.requestCheckout(b)
                                }
                                Button("New Branch…") {
                                    model.pendingCreateBranchBase = .branch(b)
                                }
                                Divider()
                                Button("Delete…", role: .destructive) {
                                    model.pendingDeleteBranches = DeleteBranchesRequest(branches: [b], allowMultiSelect: false)
                                }
                                if model.branches.filter({ !$0.isCurrent }).count > 1 {
                                    Button("Delete Multiple Branches…", role: .destructive) {
                                        model.pendingDeleteBranches = DeleteBranchesRequest(branches: [b], allowMultiSelect: true)
                                    }
                                }
                            }
                            .tag(SidebarSelection.branch(b.id) as SidebarSelection?)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: Layout.sidebarMin, ideal: Layout.sidebarIdeal)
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
        .sheet(item: $model.pendingDeleteBranches) { request in
            DeleteBranchesSheet(model: model, request: request) {
                model.pendingDeleteBranches = nil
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
