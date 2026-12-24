import GitCore
import SwiftUI

struct PushSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void
    let onSwitchToPull: () -> Void
    var initialBranch: String?

    @State private var selectedLocalBranch = ""
    @State private var selectedRemote = ""
    @State private var remoteBranch = ""
    @State private var setUpstream = false
    @State private var pushAllTags = false
    @State private var forceWithLease = false

    @State private var isRunning = false
    @State private var lastOutput = ""
    @State private var failure: (any Error)? = testFailure
    /// The error the sheet opens with in a snapshot.
    static var testFailure: (any Error)?
    @State private var isRejected = false
    @State private var rejectedForce = false
    @State private var runningTask: Task<Void, Never>?

    private var localBranches: [Branch] {
        model.branches.filter { !$0.isRemote }
    }

    private var canSubmit: Bool {
        !isRunning
            && !selectedLocalBranch.isEmpty
            && !selectedRemote.isEmpty
            && !remoteBranch.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        SheetShell(
            title: "Push",
            subtitle: "Upload local commits to a remote repository",
            symbol: "arrow.up.circle.fill",
            tone: forceWithLease ? .warning : .neutral,
            gridArea: "pushSheet",
            onCancel: cancel
        ) {
            SheetSection("Destination") {
                SheetRow("Local Branch") {
                    Picker("Local Branch", selection: $selectedLocalBranch) {
                        ForEach(localBranches) { branch in
                            Text(branch.name).tag(branch.name)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning || localBranches.isEmpty)
                    .onChange(of: selectedLocalBranch) { _, _ in
                        applyDefaultsForLocalBranch()
                    }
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
                }

                SheetRowDivider()

                SheetRow("Remote Branch") {
                    TextField("Branch name", text: $remoteBranch)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Set as upstream",
                    subtitle: "Track this remote branch for future pulls",
                    isOn: $setUpstream,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Push all tags",
                    isOn: $pushAllTags,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Force push (with lease)",
                    warning: "Warning: Force push rewrites remote history.",
                    isOn: $forceWithLease,
                    disabled: isRunning
                )
            }

            if isRunning {
                SheetProgressStrip(text: lastOutput.isEmpty ? "Pushing…" : lastOutput)
            }

            if isRejected {
                SheetBanner(
                    kind: .warning,
                    message: rejectedForce
                        ? "The remote branch has commits yours never included. Pull them first, so the force push doesn’t delete them."
                        : "Remote has commits you don't have. Pull first, or force push."
                ) {
                    Button("Pull…") {
                        onSwitchToPull()
                    }
                    .controlSize(.small)
                }
            }

            if let failure, !isRejected {
                RemoteErrorBanner(error: failure, retry: startPush)
            }
        } footer: {
            Spacer()

            Button("Cancel", role: .cancel) {
                cancel()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button(forceWithLease ? "Force Push" : "Push") {
                startPush()
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(forceWithLease ? SemanticColor.warning : nil)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .onAppear {
            if selectedLocalBranch.isEmpty {
                selectedLocalBranch = initialBranch ?? model.currentBranch?.name ?? localBranches.first?.name ?? ""
            }
            applyDefaultsForLocalBranch()
        }
        .onDisappear {
            runningTask?.cancel()
        }
    }

    private func applyDefaultsForLocalBranch() {
        guard let branch = localBranches.first(where: { $0.name == selectedLocalBranch }) else { return }
        let target = PushCommand.defaultTarget(for: branch, remotes: model.remotes)
        selectedRemote = target.remote
        remoteBranch = target.remoteBranch
        setUpstream = target.setUpstream
    }

    private func startPush() {
        guard let url = model.url, !isRunning else { return }
        let trimmedRemoteBranch = remoteBranch.trimmingCharacters(in: .whitespaces)
        guard !trimmedRemoteBranch.isEmpty else { return }

        isRunning = true
        failure = nil
        isRejected = false
        lastOutput = ""

        let local = selectedLocalBranch
        let remote = selectedRemote
        let track = setUpstream
        let tags = pushAllTags
        let force = forceWithLease

        runningTask = Task {
            do {
                try await model.withWatcherSuspended {
                    try await PushCommand.push(
                        localBranch: local,
                        remote: remote,
                        remoteBranch: trimmedRemoteBranch,
                        withTags: tags,
                        setUpstream: track,
                        forceWithLease: force,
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
                isRunning = false
                runningTask = nil
                let msg = "\(error)"
                isRejected = PushCommand.isNonFastForwardRejection(msg)
                rejectedForce = force
                failure = error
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
