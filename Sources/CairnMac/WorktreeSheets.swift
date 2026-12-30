import AppKit
import GitCore
import SwiftUI

/// Add Worktree (C# `ViewModels/AddWorktree.cs`): a folder next to the repository, on a new or existing branch.
struct AddWorktreeSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void
    /// Checkout as Worktree: a free local branch is picked, a remote branch gets a new tracking branch.
    var preset: Branch?

    @State private var path = ""
    @State private var createBranch = true
    @State private var tracking: String?
    @State private var newBranch = ""
    @State private var existingBranch = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    /// Local branches not already checked out in this repository or another worktree.
    private var freeBranches: [String] {
        let used = Set(model.worktrees.map(\.branchName))
        return model.branches.filter { $0.isLocal && !$0.isCurrent && !used.contains($0.name) }.map(\.name)
    }

    private var canSubmit: Bool {
        guard !isRunning, path.hasPrefix("/"), !FileManager.default.fileExists(atPath: path) else { return false }
        return createBranch ? RefName.isValidBranchName(newBranch) : !existingBranch.isEmpty
    }

    var body: some View {
        SheetShell(
            title: "Add Worktree",
            subtitle: "Check out another branch in a linked working folder",
            symbol: "square.split.2x1.fill",
            gridArea: "addWorktreeSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Worktree") {
                SheetRow("Folder") {
                    HStack(spacing: Space.sm) {
                        TextField("Folder", text: $path)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .disabled(isRunning)
                        Button("Choose…", action: choose)
                            .tint(nil)
                            .controlSize(.small)
                            .disabled(isRunning)
                    }
                    .frame(width: Layout.sheetFieldWidth)
                }

                SheetRowDivider()

                SheetRow("Branch") {
                    Picker("Branch", selection: $createBranch) {
                        Text("New branch").tag(true)
                        Text("Existing branch").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .zoomDrawn()
                    .frame(width: Layout.sheetFieldWidth)
                    .disabled(isRunning)
                }

                SheetRowDivider()

                if createBranch {
                    SheetRow("Name") {
                        TextField("Name", text: $newBranch, prompt: Text("feature/name"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Layout.sheetFieldWidth)
                            .disabled(isRunning)
                            .onChange(of: newBranch) { old, new in
                                // Keep the folder name following the branch until the user edits it.
                                if path == model.suggestedWorktreePath(for: old) { path = model.suggestedWorktreePath(for: new) }
                            }
                    }
                } else {
                    SheetRow("Name") {
                        Picker("Name", selection: $existingBranch) {
                            ForEach(freeBranches, id: \.self) { Text($0).tag($0) }
                        }
                        .sheetPopup()
                        .disabled(isRunning || freeBranches.isEmpty)
                    }
                }
            }

            if FileManager.default.fileExists(atPath: path) {
                SheetBanner(kind: .warning, message: "A file or folder already exists at this path.")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)) }
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(isRunning)
            Button("Add Worktree") { Task { await submit() } }
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(!canSubmit)
        }
        .onAppear {
            existingBranch = freeBranches.first ?? ""
            if let preset, let pair = preset.remoteAndBranch {
                newBranch = pair.branch
                tracking = preset.name
            } else if let preset, freeBranches.contains(preset.name) {
                createBranch = false
                existingBranch = preset.name
                path = model.suggestedWorktreePath(for: preset.name)
                return
            }
            path = model.suggestedWorktreePath(for: newBranch)
        }
    }

    private func choose() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        panel.directoryURL = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        defer { isRunning = false }
        let args = createBranch
            ? Worktrees.addArgs(path: path, newBranch: newBranch, tracking: tracking)
            : Worktrees.addArgs(path: path, existingBranch: existingBranch)
        do {
            _ = try await Git.run(args, in: url)
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = "\(error)"
        }
    }
}

extension RepoModel {
    /// `<parent>/<repo>-<branch>`, e.g. `~/code/app-feature-login`.
    func suggestedWorktreePath(for branch: String) -> String {
        guard let url else { return "" }
        let suffix = branch.isEmpty ? "worktree" : branch.replacingOccurrences(of: "/", with: "-")
        return url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent)-\(suffix)").path
    }
}

/// Remove Worktree (C# `ViewModels/RemoveWorktree.cs`), with an optional force for unclean folders.
struct RemoveWorktreeSheet: View {
    @Bindable var model: RepoModel
    let worktree: Worktree
    let onDismiss: () -> Void

    @State private var force = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Remove Worktree",
            subtitle: "The folder is deleted. Its branch stays in this repository.",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "removeWorktreeSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Worktree") {
                SheetRow("Folder") {
                    Text(worktree.path)
                        .font(.scaled(.callout).monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(worktree.path)
                }

                SheetRowDivider()

                SheetRow("Branch") {
                    if worktree.isDetached {
                        Text("Detached")
                            .foregroundStyle(.secondary)
                    } else {
                        RefBadgeView(name: worktree.branchName, kind: .localBranch)
                    }
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Remove even with uncommitted or untracked files",
                    isOn: $force,
                    disabled: isRunning
                )
            }

            if force {
                SheetBanner(kind: AppSettings.shared.value.recoveryEnabled ? .info : .warning,
                            message: AppSettings.shared.value.recoveryEnabled
                                ? RecoveryCopy.keptNote(days: AppSettings.shared.value.recoveryDays, what: "this worktree's uncommitted files")
                                    + " Neither is what is inside submodules."
                                : "Uncommitted and untracked files in this worktree will be permanently lost.")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(isRunning)
            Button("Remove Worktree", role: .destructive) { Task { await submit() } }
                .zoomedButtonStyle(.glassProminent)
                .tint(.red)
                .sheetKey(.confirmDeletion)
                .disabled(isRunning)
        }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            _ = try await Git.run(Worktrees.removeArgs(path: worktree.path, force: force), in: url)
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = "\(error)"
        }
    }
}
