import AppKit
import GitCore
import SwiftUI

/// Add Worktree (C# `ViewModels/AddWorktree.cs`): a folder next to the repository, on a new or existing branch.
struct AddWorktreeSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var path = ""
    @State private var createBranch = true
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Add Worktree")
                .font(.headline)
                .gridProbe("title", area: "addWorktreeSheet")

            Form {
                LabeledContent("Folder") {
                    HStack(spacing: Space.sm) {
                        TextField("Folder", text: $path).labelsHidden()
                        Button("Choose…", action: choose)
                    }
                }
                Picker("Branch", selection: $createBranch) {
                    Text("New branch").tag(true)
                    Text("Existing branch").tag(false)
                }
                .pickerStyle(.radioGroup)
                if createBranch {
                    TextField("Name", text: $newBranch, prompt: Text("feature/name"))
                        .onChange(of: newBranch) { old, new in
                            // Keep the folder name following the branch until the user edits it.
                            if path == suggestedPath(for: old) { path = suggestedPath(for: new) }
                        }
                } else {
                    Picker("Name", selection: $existingBranch) {
                        ForEach(freeBranches, id: \.self) { Text($0).tag($0) }
                    }
                    .disabled(freeBranches.isEmpty)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("form", area: "addWorktreeSheet")
            .disabled(isRunning)

            if FileManager.default.fileExists(atPath: path) {
                Text("A file or folder already exists at this path.").font(.caption).foregroundStyle(SemanticColor.warning)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(SemanticColor.error)
            }

            HStack(spacing: Space.sm) {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Add Worktree") { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
            .gridProbe("actions", area: "addWorktreeSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("addWorktreeSheet", inset: Space.margin)
        .onAppear {
            path = suggestedPath(for: newBranch)
            existingBranch = freeBranches.first ?? ""
        }
    }

    /// `<parent>/<repo>-<branch>`, e.g. `~/code/app-feature-login`.
    private func suggestedPath(for branch: String) -> String {
        guard let url = model.url else { return "" }
        let suffix = branch.isEmpty ? "worktree" : branch.replacingOccurrences(of: "/", with: "-")
        return url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent)-\(suffix)").path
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
            ? Worktrees.addArgs(path: path, newBranch: newBranch)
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

/// Remove Worktree (C# `ViewModels/RemoveWorktree.cs`), with an optional force for unclean folders.
struct RemoveWorktreeSheet: View {
    @Bindable var model: RepoModel
    let worktree: Worktree
    let onDismiss: () -> Void

    @State private var force = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Remove Worktree")
                .font(.headline)
                .gridProbe("title", area: "removeWorktreeSheet")

            Form {
                LabeledContent("Folder") { Text(worktree.path).lineLimit(1).truncationMode(.middle).help(worktree.path) }
                LabeledContent("Branch") { Text(worktree.isDetached ? "Detached" : worktree.branchName) }
                Toggle("Remove even with uncommitted or untracked files", isOn: $force)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("form", area: "removeWorktreeSheet")

            Text("The folder is deleted. Its branch stays in this repository.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(SemanticColor.error)
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Remove Worktree", role: .destructive) { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .tint(SemanticColor.error)
                    .disabled(isRunning)
            }
            .gridProbe("actions", area: "removeWorktreeSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("removeWorktreeSheet", inset: Space.margin)
        .noInitialFocus()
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
