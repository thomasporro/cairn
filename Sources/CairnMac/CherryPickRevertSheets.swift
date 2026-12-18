import GitCore
import SwiftUI

struct CherryPickSheet: View {
    @Bindable var model: RepoModel
    let commits: [Commit]
    let onDismiss: () -> Void

    @State private var mainline = 1
    @State private var appendSourceToMessage = true
    @State private var autoCommit = true
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var mergeTarget: Commit? {
        commits.count == 1 && commits[0].parents.count > 1 ? commits[0] : nil
    }

    private func parentLabel(for sha: String, index: Int) -> String {
        let short = String(sha.prefix(8))
        if let found = model.commits.first(where: { $0.sha == sha }) {
            return "#\(index) \(short) — \(found.subject)"
        }
        return "#\(index) \(short)"
    }

    var body: some View {
        SheetShell(
            title: commits.count > 1 ? "Cherry-Pick \(commits.count) Commits" : "Cherry-Pick Commit",
            subtitle: "Apply changes from selected commits onto your current branch",
            symbol: "sparkles",
            gridArea: "cherryPickSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Target") {
                if let first = commits.first, commits.count == 1 {
                    SheetRow("Commit") {
                        HStack(spacing: Space.xs) {
                            Text(first.shortSHA)
                                .font(.scaled(.callout).monospaced())
                                .foregroundStyle(Palette.accentText)
                            Text(first.subject)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(first.subject)
                        }
                    }
                } else {
                    SheetRow("Commits") {
                        Text("\(commits.count) selected")
                            .foregroundStyle(.secondary)
                    }
                }

                if let merge = mergeTarget {
                    SheetRowDivider()
                    SheetRow("Mainline", caption: "Parent to treat as mainline (-m)") {
                        Picker("Mainline", selection: $mainline) {
                            ForEach(Array(merge.parents.enumerated()), id: \.offset) { idx, parentSHA in
                                Text(parentLabel(for: parentSHA, index: idx + 1)).tag(idx + 1)
                            }
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: Zoom.pt(224))
                        .disabled(isRunning)
                    }
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Append source commit SHA",
                    subtitle: "Append “(cherry picked from commit …)” to message (-x)",
                    isOn: $appendSourceToMessage,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Auto-commit changes",
                    subtitle: "Turn off to stage changes without committing (-n)",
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
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)
            .disabled(isRunning)

            Button("Cherry-Pick") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning || commits.isEmpty)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning, !commits.isEmpty else { return }
        isRunning = true
        errorMessage = nil

        let shas = commits.map(\.sha)
        let noCommit = !autoCommit
        let appendSource = appendSourceToMessage
        let chosenMainline: Int? = mergeTarget != nil ? mainline : nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await CherryPickCommand.run(
                        commits: shas,
                        noCommit: noCommit,
                        appendSourceToMessage: appendSource,
                        mainline: chosenMainline,
                        in: url
                    )
                }
                if noCommit, commits.count > 1, model.commitMessage.isEmpty {
                    model.commitMessage = CommitBatch(commits.reversed()).combinedCherryPickMessage
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if CherryPickCommand.isInProgress(in: url) {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}

struct RevertSheet: View {
    @Bindable var model: RepoModel
    let commit: Commit
    let onDismiss: () -> Void

    @State private var mainline = 1
    @State private var autoCommit = true
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var isMerge: Bool { commit.parents.count > 1 }

    private func parentLabel(for sha: String, index: Int) -> String {
        let short = String(sha.prefix(8))
        if let found = model.commits.first(where: { $0.sha == sha }) {
            return "#\(index) \(short) — \(found.subject)"
        }
        return "#\(index) \(short)"
    }

    var body: some View {
        SheetShell(
            title: "Revert Commit",
            subtitle: "Create a new commit that undoes the selected commit",
            symbol: "arrow.uturn.backward.circle.fill",
            gridArea: "revertSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Target") {
                SheetRow("Commit") {
                    HStack(spacing: Space.xs) {
                        Text(commit.shortSHA)
                            .font(.scaled(.callout).monospaced())
                            .foregroundStyle(Palette.accentText)
                        Text(commit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    }
                }

                if isMerge {
                    SheetRowDivider()
                    SheetRow("Mainline") {
                        Picker("Mainline", selection: $mainline) {
                            ForEach(Array(commit.parents.enumerated()), id: \.offset) { idx, parentSHA in
                                Text(parentLabel(for: parentSHA, index: idx + 1)).tag(idx + 1)
                            }
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: Zoom.pt(224))
                        .disabled(isRunning)
                    }
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Auto-commit changes",
                    subtitle: "Turn off to stage revert changes without committing (--no-commit)",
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
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)
            .disabled(isRunning)

            Button("Revert") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let sha = commit.sha
        let shouldAutoCommit = autoCommit
        let chosenMainline: Int? = isMerge ? mainline : nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RevertCommand.run(
                        commit: sha,
                        autoCommit: shouldAutoCommit,
                        mainline: chosenMainline,
                        in: url
                    )
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if RevertCommand.isInProgress(in: url) {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}
