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
                        .tag(SidebarSelection.branch(b.id) as SidebarSelection?)
                    }
                }
                Section("Remote") {
                    ForEach(model.branches.filter(\.isRemote)) { b in
                        Label(b.name, systemImage: "network")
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
                history
                    .navigationSplitViewColumnWidth(min: Layout.historyMin, ideal: Layout.historyIdeal)
            }
        } detail: {
            if model.sidebarSelection == .localChanges {
                DiffView(target: model.activeLocalDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide)
                    .navigationSplitViewColumnWidth(min: Layout.detailMin, ideal: Layout.detailIdeal)
            } else {
                Group {
                    if model.selectedCommit == nil {
                        ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                    } else {
                        VSplitView {
                            List(model.files, selection: $model.selectedCommitFile) { f in
                                HStack(spacing: Space.sm) {
                                    Text(f.status)
                                        .font(.caption.monospaced().bold())
                                        .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                                        .background(SemanticColor.badgeFill(for: color(for: f.status)),
                                                    in: RoundedRectangle(cornerRadius: Radius.badge))
                                        .foregroundStyle(color(for: f.status))
                                    Text(f.path).lineLimit(1).truncationMode(.middle)
                                        .help(f.path)
                                }
                                .tag(f.id)
                            }
                            .frame(
                                minHeight: Layout.commitFilesMinHeight,
                                idealHeight: Layout.commitFilesIdealHeight,
                                maxHeight: Layout.commitFilesMaxHeight
                            )

                            DiffView(target: model.activeCommitDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide)
                                .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
                        }
                    }
                }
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

    @ViewBuilder private var history: some View {
        if let error = model.error {
            ContentUnavailableView("Git Error", systemImage: "exclamationmark.triangle", description: Text(error))
        } else {
            VStack(spacing: 0) {
                if !model.localChanges.isEmpty {
                    Button {
                        model.sidebarSelection = .localChanges
                    } label: {
                        HStack(spacing: Space.sm) {
                            Image(systemName: "square.and.pencil")
                                .foregroundStyle(Palette.accent)
                            Text("Local Changes")
                                .fontWeight(.medium)
                            Text("(\(model.localChanges.count))")
                                .foregroundStyle(.secondary)
                            Spacer()
                            if model.hasConflicts {
                                Label("Conflict", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(SemanticColor.warning)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(.bar)
                    .overlay(alignment: .bottom) { Divider() }
                    .gridProbe("localChangesBar", area: "history")
                }

                Table(model.commits, selection: $model.selectedCommit) {
                    TableColumn("Subject") { c in
                        HStack(spacing: Space.xs) {
                            ForEach(c.refs, id: \.self) { ref in
                                Text(ref)
                                    .font(.caption)
                                    .foregroundStyle(Palette.accentText)
                                    .padding(.horizontal, Space.sm)
                                    .padding(.vertical, 1)
                                    .background(Surface.refFill, in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            Text(c.subject)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(c.subject)
                        }
                    }
                    .width(min: Layout.subjectColumnMin, ideal: Layout.subjectColumnIdeal)
                    TableColumn("Author", value: \.author)
                        .width(min: Layout.authorColumnMin, ideal: Layout.authorColumnIdeal)
                    TableColumn("Date") { c in
                        Text(c.date, format: .dateTime.year().month().day().hour().minute())
                    }
                    .width(min: Layout.dateColumnMin, ideal: Layout.dateColumnIdeal)
                    TableColumn("SHA") { c in Text(c.shortSHA).monospaced() }
                        .width(Layout.shaColumnWidth)
                }
                .gridProbe("commitTable", area: "history")
            }
            .gridArea("history", inset: 0)
        }
    }

    private func color(for status: String) -> Color {
        switch status {
        case "A": SemanticColor.added
        case "D": SemanticColor.deleted
        case "R", "C": SemanticColor.renamed
        default: SemanticColor.modified
        }
    }
}
