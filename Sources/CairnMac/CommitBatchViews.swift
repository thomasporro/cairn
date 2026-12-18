import GitCore
import SwiftUI

/// What several selected commits can do, in their context menu and in the detail pane.
struct CommitBatchMenu: View {
    let model: RepoModel
    let batch: CommitBatch

    var body: some View {
        let count = batch.commits.count
        if count == 2 {
            Button("Compare Commits") {
                model.activeSheet = .compare(start: batch.commits[1].id, end: batch.commits[0].id)
            }
            Divider()
        }
        if batch.canCherryPick {
            Button("Cherry-Pick \(count) Commits…") { model.activeSheet = .cherryPick(batch.oldestFirst) }
        }
        if batch.canMerge {
            Button("Merge \(count) Commits…") { model.activeSheet = .mergeCommits(batch.commits) }
        }
        if let base = model.squashBase(of: batch) {
            Button("Squash \(count) Commits…") {
                model.activeSheet = .interactiveRebase(base, squashing: Set(batch.commits.map(\.id)))
            }
        }
        Button("Save as Patches…") { model.savePatches(batch) }
        Divider()
        Menu("Copy") {
            Button("Copy SHAs") { model.copyToPasteboard(batch.shas) }
            Button("Copy Subjects") { model.copyToPasteboard(batch.subjects) }
            Button("Copy Commit Messages") { Task { await model.copyMessages(of: batch) } }
            Button("Copy SHAs and Subjects") { model.copyToPasteboard(batch.shasAndSubjects) }
        }
    }
}

/// The detail pane while several commits are selected.
struct CommitBatchView: View {
    let model: RepoModel
    let batch: CommitBatch

    var body: some View {
        ContentUnavailableView {
            Label("\(batch.commits.count) Commits Selected", systemImage: "square.stack")
        } description: {
            Text("Select one commit to see its details.")
        } actions: {
            Menu { CommitBatchMenu(model: model, batch: batch) } label: { ZoomedControlLabel(title: "Actions") }
                .fixedSize()
                .help("Act on the selected commits")
        }
        .zoomedEmptyState()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Mirrors `ViewModels/MergeMultiple.cs`.
struct MergeCommitsSheet: View {
    @Bindable var model: RepoModel
    let commits: [Commit]
    let onDismiss: () -> Void

    @State private var strategy: MergeStrategy = .automatic
    @State private var autoCommit = true
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Merge \(commits.count) Commits",
            subtitle: "Combine them into \(model.currentBranch?.name ?? "HEAD")",
            symbol: "arrow.triangle.merge",
            gridArea: "mergeCommitsSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Commits") {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.sm) {
                        ForEach(commits) { commit in
                            HStack(spacing: Space.sm) {
                                Text(commit.shortSHA)
                                    .font(.scaled(.callout).monospaced())
                                    .foregroundStyle(Palette.accentText)
                                Text(commit.subject)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(commit.subject)
                            }
                        }
                    }
                    .padding(Space.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Layout.commitEditorMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }

            SheetSection("Options") {
                SheetRow("Strategy", caption: strategy.description) {
                    Picker("Strategy", selection: $strategy) {
                        ForEach(MergeStrategy.allCases) { Text($0.title).tag($0) }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning)
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Auto-commit changes",
                    subtitle: "Turn off to stage the result without committing",
                    isOn: $autoCommit,
                    disabled: isRunning
                )
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
            }
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

            Button("Merge") { submit() }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        let sources = commits.map { MergeCommand.sourceName(for: $0, branches: model.branches, tags: model.tags) }
        let args = MergeCommand.args(sources: sources, strategy: strategy, commits: autoCommit)

        Task {
            var failure: String?
            do {
                try await model.withSubmodulesFollowing { _ = try await Git.run(args, in: url) }
            } catch {
                failure = "\(error)"
            }
            await model.reload()
            isRunning = false
            if model.hasConflicts || model.isMergeInProgress {
                model.sidebarSelection = .localChanges
                onDismiss()
            } else if let failure {
                errorMessage = failure
            } else {
                onDismiss()
            }
        }
    }
}
