import GitCore
import SwiftUI

enum RebaseTarget: Identifiable, Hashable {
    case branch(Branch)
    case commit(Commit)

    var id: String {
        switch self {
        case .branch(let b): "branch:\(b.ref)"
        case .commit(let c): "commit:\(c.sha)"
        }
    }

    var revision: String {
        switch self {
        case .branch(let b): b.name
        case .commit(let c): c.sha
        }
    }

    var iconName: String {
        switch self {
        case .branch: "arrow.triangle.branch"
        case .commit: "circle.fill"
        }
    }

    var label: String {
        switch self {
        case .branch(let b): b.name
        case .commit(let c): "\(c.shortSHA) \(c.subject)"
        }
    }
}

struct RebaseSheet: View {
    @Bindable var model: RepoModel
    let target: RebaseTarget
    let onDismiss: () -> Void

    @State private var autoStash = true
    @State private var noVerify = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Rebase Current Branch",
            subtitle: "Replay your current branch commits onto a new base",
            symbol: "arrow.triangle.pull",
            gridArea: "rebaseSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            if case .branch(let targetBranch) = target, let current = model.currentBranch {
                SheetRefFlowCard(
                    sourceLabel: "Branch",
                    sourceName: current.name,
                    sourceKind: .head,
                    targetLabel: "Onto",
                    targetName: targetBranch.name,
                    targetKind: targetBranch.isRemote ? .remoteBranch : .localBranch
                )
            } else {
                SheetSection("Target") {
                    if let current = model.currentBranch {
                        SheetRow("Branch") {
                            RefBadgeView(name: current.name, kind: .head)
                        }
                        SheetRowDivider()
                    }
                    SheetRow("Onto") {
                        Label(target.label, systemImage: target.iconName)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(target.label)
                    }
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Auto-stash local changes",
                    subtitle: "Automatically stash and reapply uncommitted changes (--autostash)",
                    isOn: $autoStash,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Bypass hooks",
                    subtitle: "Skip pre-rebase git hooks (--no-verify)",
                    isOn: $noVerify,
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

            Button("Rebase") {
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

        let rev = target.revision
        let stash = autoStash
        let bypass = noVerify

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RebaseCommand.rebase(onto: rev, autoStash: stash, noVerify: bypass, in: url)
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if InProgressCommand.detect(in: url)?.operation == .rebase {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}
