import GitCore
import SwiftUI

enum BranchBase: Identifiable, Hashable {
    case branch(Branch)
    case commit(Commit)
    case tag(name: String, sha: String)
    case revision(label: String, sha: String)

    var id: String {
        switch self {
        case .branch(let b): "branch:\(b.ref)"
        case .commit(let c): "commit:\(c.sha)"
        case .tag(let name, _): "tag:\(name)"
        case .revision(_, let sha): "revision:\(sha)"
        }
    }

    var revision: String {
        switch self {
        case .branch(let b): b.ref
        case .commit(let c): c.sha
        case .tag(_, let sha): sha
        case .revision(_, let sha): sha
        }
    }

    var iconName: String {
        switch self {
        case .branch: "arrow.triangle.branch"
        case .commit: "circle.fill"
        case .tag: "tag"
        case .revision: "clock.arrow.circlepath"
        }
    }

    var label: String {
        switch self {
        case .branch(let b): b.name
        case .commit(let c): "\(c.shortSHA) \(c.subject)"
        case .tag(let name, _): name
        case .revision(let label, _): label
        }
    }
}

struct CreateBranchSheet: View {
    @Bindable var model: RepoModel
    let base: BranchBase
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var checkoutAfterCreated = true
    @State private var allowOverwrite = false
    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isNameTaken: Bool {
        model.branches.contains { $0.isLocal && $0.name == trimmedName }
    }

    private var validationError: String? {
        guard !trimmedName.isEmpty else { return nil }
        if !RefName.isValidBranchName(trimmedName) {
            return "Invalid branch name format."
        }
        if !allowOverwrite && isNameTaken {
            return "A local branch named \"\(trimmedName)\" already exists."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && validationError == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Create Branch")
                .font(.headline)
                .gridProbe("createBranchTitle", area: "createBranchSheet")

            Form {
                LabeledContent("Based On") {
                    Label(base.label, systemImage: base.iconName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(base.label)
                }

                TextField("Name", text: $name, prompt: Text("feature/my-branch"))
                    .disabled(isRunning)

                Toggle("Checkout after creating", isOn: $checkoutAfterCreated)
                    .disabled(isRunning)

                Toggle("Overwrite existing branch", isOn: $allowOverwrite)
                    .disabled(isRunning)

                if checkoutAfterCreated && !model.localChanges.isEmpty {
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
            .gridProbe("createBranchForm", area: "createBranchSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("createBranchError", area: "createBranchSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Create") {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("createBranchActions", area: "createBranchSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("createBranchSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if case .branch(let b) = base, b.isRemote, name.isEmpty {
                name = b.remoteAndBranch?.branch ?? b.name
            }
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let branchName = trimmedName
        let revision = base.revision
        let shouldCheckout = checkoutAfterCreated
        let overwrite = allowOverwrite
        let replacesBranch = overwrite && isNameTaken
        let action = model.localChanges.isEmpty ? DealWithLocalChanges.doNothing : localChangesAction

        Task {
            var confirmed = true
            if shouldCheckout {
                confirmed = await model.confirmLeavingCommits(for: revision)
            }
            if confirmed, replacesBranch {
                confirmed = await model.confirmOverwriting(branch: branchName, with: revision)
            }
            guard confirmed else {
                isRunning = false
                return
            }
            do {
                try await model.withSubmodulesFollowing {
                    try await BranchCommand.create(
                        name: branchName,
                        basedOn: revision,
                        checkout: shouldCheckout,
                        allowOverwrite: overwrite,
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
