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
        SheetShell(
            title: "Reset Current Branch",
            subtitle: "Move the current branch pointer to a different commit",
            symbol: "arrow.counterclockwise.circle.fill",
            tone: mode == .hard ? .destructive : .warning,
            gridArea: "resetSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Target") {
                if let current = model.currentBranch {
                    SheetRow("Branch") {
                        RefBadgeView(name: current.name, kind: .head)
                    }
                    SheetRowDivider()
                }

                SheetRow("Move To") {
                    HStack(spacing: Space.xs) {
                        Text(targetCommit.shortSHA)
                            .font(.scaled(.callout).monospaced())
                            .foregroundStyle(Palette.accentText)
                        Text(targetCommit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(targetCommit.subject)
                    }
                }

                SheetRowDivider()

                SheetRow("Mode", caption: mode.summary) {
                    Picker("Mode", selection: $mode) {
                        ForEach(ResetMode.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning)
                }
            }

            if mode == .hard {
                SheetBanner(
                    kind: .warning,
                    message: "Hard reset permanently discards all uncommitted staged and working tree changes. You can’t undo this action."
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
            .sheetKey(.cancelSheet)
            .disabled(isRunning)

            if mode == .hard {
                Button("Hard Reset", role: .destructive) {
                    submit()
                }
                .zoomedButtonStyle(.glassProminent)
                .tint(.red)
                .sheetKey(.confirmDeletion)
                .disabled(isRunning)
            } else {
                Button("Reset") {
                    submit()
                }
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(isRunning)
            }
        }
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
