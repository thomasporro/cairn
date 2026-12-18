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
        SheetShell(
            title: "Pull",
            subtitle: "Fetch and integrate remote commits into your current branch",
            symbol: "arrow.down.to.line.circle.fill",
            gridArea: "pullSheet",
            onCancel: cancel
        ) {
            if !hasUpstream {
                SheetBanner(kind: .warning, message: "This branch has no upstream configured.")
            }

            SheetSection("Target") {
                SheetRow("Into") {
                    RefBadgeView(name: currentBranch?.name ?? "HEAD", kind: .head)
                }

                SheetRowDivider()

                SheetRow("Remote") {
                    Picker("Remote", selection: $selectedRemote) {
                        ForEach(model.remotes) { remote in
                            Text(remote.name).tag(remote.name)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning || model.remotes.isEmpty)
                    .onChange(of: selectedRemote) { _, _ in
                        syncSelectedRemoteBranch()
                    }
                }

                SheetRowDivider()

                SheetRow("Remote Branch") {
                    Picker("Remote Branch", selection: $selectedRemoteBranch) {
                        ForEach(remoteBranchesForSelectedRemote, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning || remoteBranchesForSelectedRemote.isEmpty)
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Use rebase instead of merge",
                    subtitle: "Replay local commits on top of the fetched branch",
                    isOn: $useRebase,
                    disabled: isRunning
                )

                if !model.localChanges.isEmpty {
                    SheetRowDivider()

                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning)
                    }
                }
            }

            if isRunning {
                SheetProgressStrip(text: lastOutput.isEmpty ? "Pulling…" : lastOutput)
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()

            Button("Cancel", role: .cancel) {
                cancel()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button("Pull") {
                startPull()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning || selectedRemote.isEmpty || selectedRemoteBranch.isEmpty)
        }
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
