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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(branch.isRemote ? "Checkout Remote Branch" : "Checkout Branch")
                .font(.headline)
                .gridProbe("checkoutTitle", area: "checkoutSheet")

            Form {
                if branch.isRemote {
                    LabeledContent("Tracking") {
                        Text(branch.name)
                            .fontWeight(.medium)
                    }
                    TextField("Local Branch", text: $localBranchName)
                        .disabled(isRunning)
                        // The choice was about the old name.
                        .onChange(of: targetLocal) { _, _ in allowOverwrite = false }
                    if isNameTaken {
                        Toggle("Overwrite existing branch", isOn: $allowOverwrite)
                            .disabled(isRunning)
                    }
                } else {
                    LabeledContent("Branch") {
                        Text(branch.name)
                            .fontWeight(.medium)
                    }
                }

                if !model.localChanges.isEmpty {
                    Picker("Local Changes", selection: $localChangesAction) {
                        Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                        Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                        Text("Discard").tag(DealWithLocalChanges.discard)
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("checkoutForm", area: "checkoutSheet")

            if let message {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("checkoutError", area: "checkoutSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Checkout") {
                    performCheckout()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || (branch.isRemote && targetLocal.isEmpty) || (isNameTaken && !allowOverwrite))
            }
            .gridProbe("checkoutActions", area: "checkoutSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("checkoutSheet", inset: Space.margin)
        .noInitialFocus()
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Checkout and Fast-Forward")
                .font(.headline)
                .gridProbe("checkoutFFTitle", area: "checkoutFFSheet")

            Form {
                LabeledContent("Branch") {
                    HStack(spacing: Space.sm) {
                        Label(localBranch.name, systemImage: "arrow.triangle.branch")
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(localBranch.name)
                        if localBranch.behind > 0 {
                            Text("↓\(localBranch.behind)")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.xs)
                                .padding(.vertical, 2)
                                .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
                        }
                    }
                }

                LabeledContent("Fast-Forward to") {
                    Label(remoteBranch.name, systemImage: "cloud")
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(remoteBranch.name)
                }

                if !model.localChanges.isEmpty {
                    Picker("Local Changes", selection: $localChangesAction) {
                        Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                        Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                        Text("Discard").tag(DealWithLocalChanges.discard)
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("checkoutFFForm", area: "checkoutFFSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("checkoutFFError", area: "checkoutFFSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Checkout & Fast-Forward") {
                    performFastForward()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("checkoutFFActions", area: "checkoutFFSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("checkoutFFSheet", inset: Space.margin)
        .noInitialFocus()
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Checkout Detached HEAD")
                .font(.headline)
                .gridProbe("checkoutDetachedTitle", area: "checkoutDetachedSheet")

            Form {
                LabeledContent("Commit") {
                    HStack(spacing: Space.sm) {
                        Text(commit.shortSHA)
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(SemanticColor.warning)
                        Text(commit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    }
                }

                if !model.localChanges.isEmpty {
                    Picker("Local Changes", selection: $localChangesAction) {
                        Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                        Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                        Text("Discard").tag(DealWithLocalChanges.discard)
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("checkoutDetachedForm", area: "checkoutDetachedSheet")

            HStack(alignment: .top, spacing: Space.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                Text("You will be in a detached HEAD state. New commits will not belong to any branch unless you create one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .gridProbe("checkoutDetachedWarning", area: "checkoutDetachedSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("checkoutDetachedError", area: "checkoutDetachedSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Checkout") {
                    performCheckout()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("checkoutDetachedActions", area: "checkoutDetachedSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("checkoutDetachedSheet", inset: Space.margin)
        .noInitialFocus()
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
