import GitCore
import SwiftUI

struct RenameBranchSheet: View {
    @Bindable var model: RepoModel
    let branch: Branch
    let onDismiss: () -> Void

    @State private var newName = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationError: String? {
        guard !trimmedName.isEmpty else { return nil }
        if !RefName.isValidBranchName(trimmedName) {
            return "Invalid branch name format."
        }
        if trimmedName != branch.name && model.branches.contains(where: { $0.isLocal && $0.name == trimmedName }) {
            return "A local branch named \"\(trimmedName)\" already exists."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && trimmedName != branch.name && validationError == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Rename Branch")
                .font(.headline)
                .gridProbe("renameTitle", area: "renameBranchSheet")

            Form {
                LabeledContent("Current Name") {
                    Text(branch.name)
                        .fontWeight(.medium)
                }
                TextField("New Name", text: $newName)
                    .disabled(isRunning)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("renameForm", area: "renameBranchSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("renameError", area: "renameBranchSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Rename") {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("renameActions", area: "renameBranchSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("renameBranchSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if newName.isEmpty {
                newName = branch.name
            }
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil
        let target = trimmedName

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await BranchCommand.rename(from: branch.name, to: target, in: url)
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

struct DeleteBranchesRequest: Identifiable, Hashable {
    let id = UUID()
    let branches: [Branch]
    let allowMultiSelect: Bool
}

struct DeleteBranchesSheet: View {
    @Bindable var model: RepoModel
    let request: DeleteBranchesRequest
    let onDismiss: () -> Void

    @State private var selectedRefs: Set<String> = []
    @State private var forceDelete = false
    @State private var deleteUpstream = false
    @State private var isRunning = false
    @State private var needsForcePrompt = false
    @State private var errorMessage: String?

    private var candidates: [Branch] {
        if request.allowMultiSelect {
            return model.branches.filter { !$0.isCurrent }
        }
        return request.branches
    }

    private var targets: [Branch] {
        if request.allowMultiSelect {
            return candidates.filter { selectedRefs.contains($0.ref) }
        }
        return request.branches
    }

    private var hasTrackableUpstream: Bool {
        targets.contains { $0.isLocal && $0.upstreamRemoteAndBranch != nil }
    }

    private var title: String {
        if request.allowMultiSelect {
            return "Delete Multiple Branches"
        }
        return targets.count == 1 ? "Delete Branch" : "Delete \(targets.count) Branches"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(title)
                .font(.headline)
                .gridProbe("deleteBranchTitle", area: "deleteBranchSheet")

            Form {
                if request.allowMultiSelect {
                    Section("Branches") {
                        ForEach(candidates) { branch in
                            Toggle(isOn: Binding(
                                get: { selectedRefs.contains(branch.ref) },
                                set: { checked in
                                    if checked { selectedRefs.insert(branch.ref) } else { selectedRefs.remove(branch.ref) }
                                }
                            )) {
                                Label(branch.name, systemImage: branch.isRemote ? "network" : "arrow.triangle.branch")
                            }
                            .disabled(isRunning)
                        }
                    }
                } else if let single = targets.first {
                    LabeledContent("Branch") {
                        Label(single.name, systemImage: single.isRemote ? "network" : "arrow.triangle.branch")
                            .fontWeight(.medium)
                    }
                }

                Toggle("Force delete", isOn: $forceDelete)
                    .disabled(isRunning)

                if hasTrackableUpstream {
                    Toggle("Also delete remote tracking branch", isOn: $deleteUpstream)
                        .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent(max: 320)
            .gridProbe("deleteBranchForm", area: "deleteBranchSheet")

            if needsForcePrompt {
                HStack(alignment: .center, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    Text("This branch is not fully merged. Force delete to remove it anyway.")
                        .font(.caption)
                    Spacer()
                    Button("Force Delete", role: .destructive) {
                        forceDelete = true
                        submit(forceOverride: true)
                    }
                    .controlSize(.small)
                }
                .padding(Space.sm)
                .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .gridProbe("deleteBranchWarning", area: "deleteBranchSheet")
            }

            if let errorMessage, !needsForcePrompt {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("deleteBranchError", area: "deleteBranchSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Delete", role: .destructive) {
                    submit(forceOverride: forceDelete)
                }
                .disabled(isRunning || targets.isEmpty)

                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .gridProbe("deleteBranchActions", area: "deleteBranchSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("deleteBranchSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            selectedRefs = Set(request.branches.map(\.ref))
        }
        .onExitCommand {
            onDismiss()
        }
    }

    private func submit(forceOverride: Bool) {
        guard let url = model.url, !isRunning, !targets.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        needsForcePrompt = false

        // A first try may have deleted some before it stopped at an unmerged one.
        let list = targets.filter { target in model.branches.contains { $0.ref == target.ref } }
        let removeUpstream = deleteUpstream

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await BranchCommand.delete(
                        branches: list,
                        force: forceOverride,
                        deleteUpstream: removeUpstream,
                        in: url
                    )
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                let msg = "\(error)"
                needsForcePrompt = !forceOverride && BranchCommand.isUnmergedDeleteError(msg)
                errorMessage = msg
            }
        }
    }
}
