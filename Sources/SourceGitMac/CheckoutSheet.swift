import GitCore
import SwiftUI

struct CheckoutSheet: View {
    @Bindable var model: RepoModel
    let branch: Branch
    let onDismiss: () -> Void

    @State private var localBranchName = ""
    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var defaultLocalName: String {
        branch.remoteAndBranch?.branch ?? branch.name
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

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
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
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || (branch.isRemote && localBranchName.trimmingCharacters(in: .whitespaces).isEmpty))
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
        let targetLocal = localBranchName.trimmingCharacters(in: .whitespaces)

        Task {
            do {
                try await model.withWatcherSuspended {
                    if branch.isRemote {
                        try await CheckoutCommand.checkoutRemoteBranch(
                            localName: targetLocal,
                            remoteBranch: branch,
                            localChangesAction: action,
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
