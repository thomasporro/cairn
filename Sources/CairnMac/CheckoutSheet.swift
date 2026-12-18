import GitCore
import SwiftUI

struct CheckoutSheet: View {
    @Bindable var model: RepoModel
    let branch: Branch
    let onDismiss: () -> Void

    @State private var localBranchName = ""
    @State private var allowOverwrite = false
    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var defaultLocalName: String {
        branch.remoteAndBranch?.branch ?? branch.name
    }

    private var targetLocal: String {
        localBranchName.trimmingCharacters(in: .whitespaces)
    }

    private var isNameTaken: Bool {
        branch.isRemote && model.branches.contains { $0.isLocal && $0.name == targetLocal }
    }

    private var message: String? {
        isNameTaken && !allowOverwrite ? "A local branch named \"\(targetLocal)\" already exists." : errorMessage
    }

    var body: some View {
        SheetShell(
            title: branch.isRemote ? "Checkout Remote Branch" : "Checkout Branch",
            subtitle: branch.isRemote
                ? "Create a local tracking branch and switch to it"
                : "Switch your working tree to this branch",
            symbol: "arrow.triangle.branch",
            gridArea: "checkoutSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Branch") {
                if branch.isRemote {
                    SheetRow("Tracking") {
                        RefBadgeView(name: branch.name, kind: .remoteBranch)
                    }

                    SheetRowDivider()

                    SheetRow("Local Branch") {
                        TextField("Local Branch", text: $localBranchName)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(224))
                            .disabled(isRunning)
                            // The choice was about the old name.
                            .onChange(of: targetLocal) { _, _ in allowOverwrite = false }
                    }

                    if isNameTaken {
                        SheetRowDivider()
                        SheetToggleRow(
                            "Overwrite existing branch",
                            warning: "Replaces the existing local branch pointer.",
                            isOn: $allowOverwrite,
                            disabled: isRunning
                        )
                    }
                } else {
                    SheetRow("Branch") {
                        RefBadgeView(name: branch.name, kind: .localBranch)
                    }
                }

                if !model.localChanges.isEmpty {
                    SheetRowDivider()
                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning)
                    }
                }
            }

            if let message {
                SheetBanner(kind: .error, message: message)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button("Checkout") {
                performCheckout()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning || (branch.isRemote && targetLocal.isEmpty) || (isNameTaken && !allowOverwrite))
        }
        .onAppear {
            if branch.isRemote && localBranchName.isEmpty {
                localBranchName = defaultLocalName
            }
        }
    }

    private func performCheckout() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let action = model.localChanges.isEmpty ? DealWithLocalChanges.doNothing : localChangesAction
        let targetLocal = targetLocal
        let overwrite = isNameTaken && allowOverwrite

        Task {
            var confirmed = await model.confirmLeavingCommits(for: branch.ref)
            if confirmed, overwrite {
                confirmed = await model.confirmOverwriting(branch: targetLocal, with: branch.ref)
            }
            guard confirmed else {
                isRunning = false
                return
            }
            do {
                try await model.withSubmodulesFollowing {
                    if branch.isRemote {
                        try await CheckoutCommand.checkoutRemoteBranch(
                            localName: targetLocal,
                            remoteBranch: branch,
                            localChangesAction: action,
                            allowOverwrite: overwrite,
                            in: url
                        )
                    } else {
                        try await CheckoutCommand.checkoutBranch(
                            branch.name,
                            localChangesAction: action,
                            in: url
                        )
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

struct CheckoutAndFastForwardSheet: View {
    @Bindable var model: RepoModel
    let localBranch: Branch
    let remoteBranch: Branch
    let onDismiss: () -> Void

    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Checkout and Fast-Forward",
            subtitle: localBranch.behind > 0
                ? "Switch to this branch and fast-forward \(localBranch.behind) commit\(localBranch.behind == 1 ? "" : "s")"
                : "Switch to this branch and fast-forward to its remote",
            symbol: "forward.fill",
            gridArea: "checkoutFFSheet",
            onCancel: onDismiss
        ) {
            SheetRefFlowCard(
                sourceLabel: "Branch",
                sourceName: localBranch.name,
                sourceKind: .localBranch,
                targetLabel: "Fast-Forward to",
                targetName: remoteBranch.name,
                targetKind: .remoteBranch
            )

            if !model.localChanges.isEmpty {
                SheetSection("Working Tree") {
                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning)
                    }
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

            Button("Checkout & Fast-Forward") {
                performFastForward()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning)
        }
    }

    private func performFastForward() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let action = model.localChanges.isEmpty ? DealWithLocalChanges.doNothing : localChangesAction
        let target = remoteBranch.head.isEmpty ? remoteBranch.ref : remoteBranch.head

        Task {
            guard await model.confirmLeavingCommits(for: target) else {
                isRunning = false
                return
            }
            do {
                try await model.withSubmodulesFollowing {
                    try await CheckoutCommand.checkoutAndFastForward(
                        localBranch: localBranch.name,
                        target: target,
                        localChangesAction: action,
                        in: url
                    )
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

struct CheckoutDetachedSheet: View {
    @Bindable var model: RepoModel
    let commit: Commit
    let onDismiss: () -> Void

    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Checkout Detached HEAD",
            subtitle: "Inspect this commit without moving any branch",
            symbol: "point.topleft.down.to.point.bottomright.curvepath",
            tone: .warning,
            gridArea: "checkoutDetachedSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Target") {
                SheetRow("Commit") {
                    HStack(spacing: Space.sm) {
                        Text(commit.shortSHA)
                            .font(.scaled(.callout, design: .monospaced))
                            .foregroundStyle(SemanticColor.warning)
                        Text(commit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    }
                }

                if !model.localChanges.isEmpty {
                    SheetRowDivider()
                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning)
                    }
                }
            }

            SheetBanner(
                kind: .warning,
                message: "You will be in a detached HEAD state. New commits will not belong to any branch unless you create one."
            )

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

            Button("Checkout") {
                performCheckout()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning)
        }
    }

    private func performCheckout() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let action = model.localChanges.isEmpty ? DealWithLocalChanges.doNothing : localChangesAction

        Task {
            guard await model.confirmLeavingCommits(for: commit.id) else {
                isRunning = false
                return
            }
            do {
                try await model.withSubmodulesFollowing {
                    try await CheckoutCommand.checkoutDetached(
                        commit.id,
                        localChangesAction: action,
                        in: url
                    )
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
