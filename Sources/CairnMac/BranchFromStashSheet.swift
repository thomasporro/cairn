import GitCore
import SwiftUI

/// Mirrors src/ViewModels/CheckoutBranchFromStash.cs.
struct BranchFromStashSheet: View {
    @Bindable var model: RepoModel
    let stash: Stash
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationError: String? {
        trimmedName.isEmpty ? nil : RefName.problem(withNewBranch: trimmedName, existing: model.branches)
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && validationError == nil
    }

    var body: some View {
        SheetShell(
            title: "Create Branch from Stash",
            subtitle: "Checks out a new branch at the commit the stash was made on",
            symbol: "arrow.triangle.branch",
            gridArea: "branchFromStashSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Branch") {
                SheetRow("Stash") {
                    HStack(spacing: Space.sm) {
                        Text(stash.subject.isEmpty ? stash.name : stash.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(stash.subject)
                        RefBadgeView(name: stash.name, kind: .stash)
                    }
                }

                SheetRowDivider()

                SheetRow("Name") {
                    TextField("Name", text: $name, prompt: Text("feature/my-branch"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(240))
                        .disabled(isRunning)
                        .onChange(of: name) { errorMessage = nil }
                }
            }

            // Git's own error first: it can fail after making the branch, when the name is taken too.
            if let message = errorMessage ?? validationError {
                SheetBanner(kind: .error, message: message)
            } else {
                SheetBanner(kind: .info, message: "The stash is removed once its changes are on the new branch.")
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

            Button("Create") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
    }

    private func submit() {
        guard canSubmit else { return }
        isRunning = true
        errorMessage = nil
        Task {
            do {
                try await model.createBranch(named: trimmedName, from: stash)
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}
