import GitCore
import SwiftUI

struct MergeSheet: View {
    @Bindable var model: RepoModel
    let sourceBranch: Branch
    let onDismiss: () -> Void
    /// Merging a tag from the tag menu: `sourceBranch` then only carries its name.
    var isTag = false

    @State private var mode: MergeMode = .default
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var targetName: String {
        model.currentBranch?.name ?? "HEAD"
    }

    var body: some View {
        SheetShell(
            title: isTag ? "Merge Tag" : "Merge Branch",
            subtitle: "Combine changes from another branch into your current branch",
            symbol: "arrow.triangle.merge",
            gridArea: "mergeSheet",
            onCancel: onDismiss
        ) {
            SheetRefFlowCard(
                sourceLabel: "Source",
                sourceName: sourceBranch.name,
                sourceKind: isTag ? .tag : sourceBranch.isRemote ? .remoteBranch : .localBranch,
                targetLabel: "Into",
                targetName: targetName,
                targetKind: .head
            )

            SheetSection("Strategy") {
                SheetRow("Merge Mode", caption: mode.description) {
                    Picker("Mode", selection: $mode) {
                        ForEach(MergeMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()

            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button("Merge") {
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
