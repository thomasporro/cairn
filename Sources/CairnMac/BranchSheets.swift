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
        SheetShell(
            title: "Rename Branch",
            subtitle: "Update the local name for this branch",
            symbol: "pencil",
            gridArea: "renameBranchSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Branch") {
                SheetRow("Current Name") {
                    RefBadgeView(name: branch.name, kind: branch.isCurrent ? .head : .localBranch)
                }

                SheetRowDivider()

                SheetRow("New Name") {
                    TextField("New Name", text: $newName)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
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
            .sheetKey(.cancelSheet)

            Button("Rename") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .sheetKey(.confirmSheet)
            .disabled(!canSubmit)
        }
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
                model.renameHistoryFilter(branch: branch, to: target)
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
        SheetShell(
            title: title,
            subtitle: "Removed branches can still be recovered from the reflog",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "deleteBranchSheet",
            onCancel: onDismiss
        ) {
            if request.allowMultiSelect {
                SheetSection("Branches") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { index, branch in
                                if index > 0 {
                                    SheetRowDivider()
                                }
                                HStack(spacing: Space.sm) {
                                    Toggle(isOn: Binding(
                                        get: { selectedRefs.contains(branch.ref) },
                                        set: { checked in
                                            if checked { selectedRefs.insert(branch.ref) } else { selectedRefs.remove(branch.ref) }
                                        }
                                    )) {
                                        RefBadgeView(
                                            name: branch.name,
                                            kind: branch.isRemote ? .remoteBranch : .localBranch
                                        )
                                    }
                                    .toggleStyle(.checkbox)
                                    .disabled(isRunning)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, Space.md)
                                .padding(.vertical, Space.sm)
                            }
                        }
                    }
                    .frame(maxHeight: Zoom.pt(200))
                }
            } else if let single = targets.first {
                SheetSection("Branch") {
                    SheetRow("Target") {
                        RefBadgeView(
                            name: single.name,
                            kind: single.isRemote ? .remoteBranch : .localBranch
                        )
                    }
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Force delete",
                    subtitle: "Delete even if commits have not been merged",
                    isOn: $forceDelete,
                    disabled: isRunning
                )

                if hasTrackableUpstream {
                    SheetRowDivider()
                    SheetToggleRow(
                        "Also delete remote tracking branch",
                        isOn: $deleteUpstream,
                        disabled: isRunning
                    )
                }
            }

            if needsForcePrompt {
                SheetBanner(
                    kind: .warning,
                    message: "This branch is not fully merged. Force delete to remove it anyway."
                ) {
                    Button("Force Delete", role: .destructive) {
                        forceDelete = true
                        submit(forceOverride: true)
                    }
                    .controlSize(.small)
                }
            }

            if let errorMessage, !needsForcePrompt {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)

            Button("Delete", role: .destructive) {
                submit(forceOverride: forceDelete)
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(.red)
            .sheetKey(.confirmDeletion)
            .disabled(isRunning || targets.isEmpty)
        }
        .onAppear {
            selectedRefs = Set(request.branches.map(\.ref))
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
            // Without its branch a pull request is closed. Also after an error, which can come after the first ones are gone.
            defer { if removeUpstream || list.contains(where: \.isRemote) { model.pullRequestsChanged() } }
            do {
                try await model.withWatcherSuspended {
                    try await BranchCommand.delete(
                        branches: list,
                        force: forceOverride,
                        deleteUpstream: removeUpstream,
                        in: url
                    )
                }
                model.removeHistoryFilters(forDeleted: list, upstreamsToo: removeUpstream)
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
