import AppKit
import GitCore
import SwiftUI

struct ContentView: View {
    @State private var model = RepoModel()
    @State private var importing = false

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
    }

    private var repositoryView: some View {
        NavigationSplitView {
            List(selection: $model.sidebarSelection) {
                Section("Workspace") {
                    HStack {
                        Label("Local Changes", systemImage: "square.and.pencil")
                        Spacer()
                        if !model.localChanges.isEmpty {
                            Text("\(model.localChanges.count)")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.2), in: Capsule())
                        }
                    }
                    .tag(SidebarSelection.localChanges as SidebarSelection?)

                    Label("History", systemImage: "square.stack.3d.up")
                        .tag(SidebarSelection.allBranches as SidebarSelection?)
                }

                Section("Local") {
                    ForEach(model.branches.filter { !$0.isRemote }) { b in
                        HStack(spacing: 4) {
                            Label(b.name, systemImage: b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
                                .fontWeight(b.isCurrent ? .semibold : .regular)
                            Spacer()
                            if b.ahead > 0 || b.behind > 0 {
                                HStack(spacing: 3) {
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
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } content: {
            if model.sidebarSelection == .localChanges {
                LocalChangesView(model: model)
                    .navigationSplitViewColumnWidth(min: 280, ideal: 360)
            } else {
                history
                    .navigationSplitViewColumnWidth(min: 400, ideal: 700)
            }
        } detail: {
            if model.sidebarSelection == .localChanges {
                DiffView(target: model.activeLocalDiffTarget, repoURL: model.url)
            } else {
                if model.selectedCommit == nil {
                    ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                } else {
                    VSplitView {
                        List(model.files, selection: $model.selectedCommitFile) { f in
                            HStack {
                                Text(f.status).monospaced().foregroundStyle(color(for: f.status))
                                Text(f.path).lineLimit(1).truncationMode(.middle)
                            }
                            .tag(f.id)
                        }
                        .frame(minHeight: 120)

                        DiffView(target: model.activeCommitDiffTarget, repoURL: model.url)
                            .frame(minHeight: 200)
                    }
                }
            }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "SourceGit")
        .toolbar {
            Button("Repositories", systemImage: "house") { model.closeRepository() }
                .help("Show Welcome Page")
            Button("Open Repository…", systemImage: "folder") { importing = true }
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
            Button("Reload", systemImage: "arrow.clockwise") { Task { await model.reload() } }
                .disabled(model.url == nil)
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
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.pencil")
                                .foregroundStyle(Color.accentColor)
                            Text("Local Changes")
                                .fontWeight(.medium)
                            Text("(\(model.localChanges.count))")
                                .foregroundStyle(.secondary)
                            Spacer()
                            if model.hasConflicts {
                                Label("Conflict", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(.bar)
                    Divider()
                }

                Table(model.commits, selection: $model.selectedCommit) {
                    TableColumn("Subject") { c in
                        HStack(spacing: 4) {
                            ForEach(c.refs, id: \.self) { ref in
                                Text(ref).font(.caption)
                                    .padding(.horizontal, 5)
                                    .background(.tint.opacity(0.2), in: .capsule)
                            }
                            Text(c.subject).lineLimit(1)
                        }
                    }
                    TableColumn("Author", value: \.author).width(min: 80, ideal: 140)
                    TableColumn("Date") { c in
                        Text(c.date, format: .dateTime.year().month().day().hour().minute())
                    }
                    .width(min: 100, ideal: 140)
                    TableColumn("SHA") { c in Text(c.shortSHA).monospaced() }.width(90)
                }
            }
        }
    }

    private func color(for status: String) -> Color {
        switch status {
        case "A": .green
        case "D": .red
        case "R", "C": .purple
        default: .orange
        }
    }
}
