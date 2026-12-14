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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(commits.count > 1 ? "Cherry-Pick \(commits.count) Commits" : "Cherry-Pick Commit")
                .font(.headline)
                .gridProbe("cherryPickTitle", area: "cherryPickSheet")

            Form {
                if let first = commits.first, commits.count == 1 {
                    LabeledContent("Commit") {
                        HStack(spacing: Space.xs) {
                            Text(first.shortSHA)
                                .font(.callout.monospaced())
                                .foregroundStyle(.secondary)
                            Text(first.subject)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                } else {
                    LabeledContent("Commits") {
                        Text("\(commits.count) selected")
                            .foregroundStyle(.secondary)
                    }
                }

                if let merge = mergeTarget {
                    Picker("Mainline", selection: $mainline) {
                        ForEach(Array(merge.parents.enumerated()), id: \.offset) { idx, parentSHA in
                            Text(parentLabel(for: parentSHA, index: idx + 1)).tag(idx + 1)
                        }
                    }
                    .disabled(isRunning)
                    .help("Select which parent to treat as mainline (-m)")
                }

                Toggle("Append source commit SHA", isOn: $appendSourceToMessage)
                    .disabled(isRunning)
                    .help("Append '(cherry picked from commit …)' to the commit message (-x)")

                Toggle("Auto-commit changes", isOn: $autoCommit)
                    .disabled(isRunning)
                    .help("Commit automatically unless conflicts occur; turn off to stage changes only (-n)")
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("cherryPickForm", area: "cherryPickSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("cherryPickError", area: "cherryPickSheet")
            }

            HStack(spacing: Space.sm) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Cherry-Pick") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || commits.isEmpty)
            }
            .gridProbe("cherryPickActions", area: "cherryPickSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("cherryPickSheet", inset: Space.margin)
        .noInitialFocus()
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Revert Commit")
                .font(.headline)
                .gridProbe("revertTitle", area: "revertSheet")

            Form {
                LabeledContent("Commit") {
                    HStack(spacing: Space.xs) {
                        Text(commit.shortSHA)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                        Text(commit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                if isMerge {
                    Picker("Mainline", selection: $mainline) {
                        ForEach(Array(commit.parents.enumerated()), id: \.offset) { idx, parentSHA in
                            Text(parentLabel(for: parentSHA, index: idx + 1)).tag(idx + 1)
                        }
                    }
                    .disabled(isRunning)
                }

                Toggle("Auto-commit changes", isOn: $autoCommit)
                    .disabled(isRunning)
                    .help("Commit the revert automatically; turn off to stage changes only (--no-commit)")
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("revertForm", area: "revertSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("revertError", area: "revertSheet")
            }

            HStack(spacing: Space.sm) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Revert") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("revertActions", area: "revertSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("revertSheet", inset: Space.margin)
        .noInitialFocus()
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
