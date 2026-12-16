import GitCore
import SwiftUI

struct ResetSheet: View {
    @Bindable var model: RepoModel
    let targetCommit: Commit
    let initialMode: ResetMode
    let onDismiss: () -> Void

    @State private var mode: ResetMode = .mixed
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Reset Current Branch")
                .font(.headline)
                .gridProbe("resetTitle", area: "resetSheet")

            Form {
                if let current = model.currentBranch {
                    LabeledContent("Branch") {
                        Label(current.name, systemImage: "arrow.triangle.branch")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                LabeledContent("Move To") {
                    HStack(spacing: Space.xs) {
                        Text(targetCommit.shortSHA)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                        Text(targetCommit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Picker("Mode", selection: $mode) {
                    ForEach(ResetMode.allCases) { item in
                        Text("\(item.title) — \(item.summary)").tag(item)
                    }
                }
                .disabled(isRunning)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("resetForm", area: "resetSheet")

            if mode == .hard {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    Text("Hard reset permanently discards all uncommitted staged and working tree changes. You can't undo this action.")
                        .font(.caption)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.sm))
                .gridProbe("resetWarning", area: "resetSheet")
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("resetError", area: "resetSheet")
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

                if mode == .hard {
                    Button("Reset", role: .destructive) {
                        submit()
                    }
                    .buttonStyle(.glassProminent)
                    .tint(SemanticColor.error)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning)
                } else {
                    Button("Reset") {
                        submit()
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning)
                }
            }
            .gridProbe("resetActions", area: "resetSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("resetSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            mode = initialMode
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let chosenMode = mode
        let sha = targetCommit.sha

        Task {
            do {
                if chosenMode == .hard {
                    try await model.withSubmodulesFollowing {
                        try await ResetCommand.reset(to: sha, mode: chosenMode, in: url)
                    }
                } else {
                    // Soft and mixed keep the files as they are, submodules included.
                    try await model.withWatcherSuspended {
                        try await ResetCommand.reset(to: sha, mode: chosenMode, in: url)
                    }
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}
