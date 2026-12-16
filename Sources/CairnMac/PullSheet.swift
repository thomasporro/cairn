import GitCore
import SwiftUI

struct PullSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var selectedRemote = ""
    @State private var selectedRemoteBranch = ""
    @State private var useRebase = false
    @State private var localChangesAction: DealWithLocalChanges = .stashAndReapply
    @State private var isRunning = false
    @State private var lastOutput = ""
    @State private var errorMessage: String?
    @State private var runningTask: Task<Void, Never>?

    private var currentBranch: Branch? {
        model.currentBranch
    }

    private var hasUpstream: Bool {
        guard let upstream = currentBranch?.upstream else { return false }
        return !upstream.isEmpty
    }

    private var remoteBranchesForSelectedRemote: [String] {
        model.branches.compactMap { branch in
            guard let pair = branch.remoteAndBranch, pair.remote == selectedRemote else { return nil }
            return pair.branch
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Pull")
                .font(.headline)
                .gridProbe("pullTitle", area: "pullSheet")

            if !hasUpstream {
                HStack(spacing: Space.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    Text("This branch has no upstream.")
                        .font(.caption)
                }
                .gridProbe("pullUpstreamNotice", area: "pullSheet")
            }

            Form {
                LabeledContent("Into") {
                    Text(currentBranch?.name ?? "HEAD")
                        .fontWeight(.medium)
                }

                Picker("Remote", selection: $selectedRemote) {
                    ForEach(model.remotes) { remote in
                        Text(remote.name).tag(remote.name)
                    }
                }
                .disabled(isRunning || model.remotes.isEmpty)
                .onChange(of: selectedRemote) { _, _ in
                    syncSelectedRemoteBranch()
                }

                Picker("Remote Branch", selection: $selectedRemoteBranch) {
                    ForEach(remoteBranchesForSelectedRemote, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .disabled(isRunning || remoteBranchesForSelectedRemote.isEmpty)

                Toggle("Use rebase instead of merge", isOn: $useRebase)
                    .disabled(isRunning)

                if !model.localChanges.isEmpty {
                    Picker("Local Changes", selection: $localChangesAction) {
                        Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                        Text("Discard").tag(DealWithLocalChanges.discard)
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("pullForm", area: "pullSheet")

            if isRunning {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lastOutput.isEmpty ? "Pulling…" : lastOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .gridProbe("pullProgress", area: "pullSheet")
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("pullError", area: "pullSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    cancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Pull") {
                    startPull()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || selectedRemote.isEmpty || selectedRemoteBranch.isEmpty)
            }
            .gridProbe("pullActions", area: "pullSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("pullSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            initializeSelection()
        }
        .onDisappear {
            runningTask?.cancel()
        }
    }

    private func initializeSelection() {
        if let upstream = currentBranch?.upstreamRemoteAndBranch,
           model.remotes.contains(where: { $0.name == upstream.remote }) {
            selectedRemote = upstream.remote
            selectedRemoteBranch = upstream.branch
        } else {
            selectedRemote = model.defaultRemoteName
            syncSelectedRemoteBranch()
        }
    }

    private func syncSelectedRemoteBranch() {
        let candidates = remoteBranchesForSelectedRemote
        if let upstream = currentBranch?.upstreamRemoteAndBranch,
           upstream.remote == selectedRemote,
           candidates.contains(upstream.branch) {
            selectedRemoteBranch = upstream.branch
        } else if let currentName = currentBranch?.name, candidates.contains(currentName) {
            selectedRemoteBranch = currentName
        } else {
            selectedRemoteBranch = candidates.first ?? ""
        }
    }

    private func startPull() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        lastOutput = ""

        let remote = selectedRemote
        // Mirror C# ViewModels/Pull.cs: when pulling the configured upstream, pass nil for branch.
        let fullSelected = "refs/remotes/\(selectedRemote)/\(selectedRemoteBranch)"
        let branchArg: String? = (currentBranch?.upstream == fullSelected) ? nil : selectedRemoteBranch
        let rebase = useRebase
        let action = model.localChanges.isEmpty ? DealWithLocalChanges.doNothing : localChangesAction

        runningTask = Task {
            do {
                try await model.withSubmodulesFollowing {
                    try await PullCommand.pull(
                        remote: remote,
                        remoteBranch: branchArg,
                        useRebase: rebase,
                        localChangesAction: action,
                        in: url
                    ) { line in
                        Task { @MainActor in
                            lastOutput = line
                        }
                    }
                }
                await model.reload()
                isRunning = false
                runningTask = nil
                onDismiss()
            } catch is CancellationError {
                isRunning = false
                runningTask = nil
            } catch {
                await model.reload()
                isRunning = false
                runningTask = nil
                if model.hasConflicts {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }

    private func cancel() {
        if isRunning {
            runningTask?.cancel()
            isRunning = false
        } else {
            onDismiss()
        }
    }
}
