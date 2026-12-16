import GitCore
import SwiftUI

struct MergeSheet: View {
    @Bindable var model: RepoModel
    let sourceBranch: Branch
    let onDismiss: () -> Void

    @State private var mode: MergeMode = .default
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var targetName: String {
        model.currentBranch?.name ?? "HEAD"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Merge Branch")
                .font(.headline)
                .gridProbe("mergeTitle", area: "mergeSheet")

            Form {
                LabeledContent("Source") {
                    Label(sourceBranch.name, systemImage: sourceBranch.isRemote ? "network" : "arrow.triangle.branch")
                        .fontWeight(.medium)
                }

                LabeledContent("Into") {
                    Label(targetName, systemImage: "checkmark.circle.fill")
                        .fontWeight(.medium)
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    Picker("Mode", selection: $mode) {
                        ForEach(MergeMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .disabled(isRunning)

                    Text(mode.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("mergeForm", area: "mergeSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("mergeError", area: "mergeSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Merge") {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("mergeActions", area: "mergeSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("mergeSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        let selectedMode = mode
        let source = sourceBranch.name

        Task {
            do {
                try await model.withSubmodulesFollowing {
                    try await MergeCommand.merge(source: source, mode: selectedMode, in: url)
                }
                if selectedMode == .squash, let squashMsg = MergeCommand.readSquashMessage(in: url) {
                    model.commitMessage = squashMsg
                    model.sidebarSelection = .localChanges
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if model.hasConflicts || model.isMergeInProgress {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}
