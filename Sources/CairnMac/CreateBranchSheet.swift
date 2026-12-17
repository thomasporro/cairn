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
        SheetShell(
            title: "Create Branch",
            subtitle: "Start a new branch from the selected reference",
            symbol: "arrow.triangle.branch",
            gridArea: "createBranchSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Branch") {
                SheetRow("Based On") {
                    baseView
                }

                SheetRowDivider()

                SheetRow("Name") {
                    TextField("Name", text: $name, prompt: Text("feature/my-branch"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .disabled(isRunning)
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Checkout after creating",
                    isOn: $checkoutAfterCreated,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Overwrite existing branch",
                    warning: isNameTaken ? "Replaces the existing branch at “\(trimmedName)”." : nil,
                    isOn: $allowOverwrite,
                    disabled: isRunning
                )

                if checkoutAfterCreated && !model.localChanges.isEmpty {
                    SheetRowDivider()
                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning)
                    }
                }
            }

            if let msg = validationError ?? errorMessage {
                SheetBanner(kind: .error, message: msg)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button("Create") {
                submit()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .onAppear {
            if case .branch(let b) = base, b.isRemote, name.isEmpty {
                name = b.remoteAndBranch?.branch ?? b.name
            }
        }
    }

    @ViewBuilder
    private var baseView: some View {
        switch base {
        case .branch(let branch):
            RefBadgeView(name: branch.name, kind: branch.isRemote ? .remoteBranch : (branch.isCurrent ? .head : .localBranch))
        case .tag(let tagName, _):
            RefBadgeView(name: tagName, kind: .tag)
        case .commit(let commit):
            HStack(spacing: Space.sm) {
                Text(commit.shortSHA)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Palette.accentText)
                Text(commit.subject)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(commit.subject)
            }
        case .revision(let label, _):
            Label(label, systemImage: base.iconName)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(label)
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
