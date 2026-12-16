import GitCore
import SwiftUI

struct PushSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void
    let onSwitchToPull: () -> Void

    @State private var selectedLocalBranch = ""
    @State private var selectedRemote = ""
    @State private var remoteBranch = ""
    @State private var setUpstream = false
    @State private var pushAllTags = false
    @State private var forceWithLease = false

    @State private var isRunning = false
    @State private var lastOutput = ""
    @State private var errorMessage: String?
    @State private var isRejected = false
    @State private var rejectedForce = false
    @State private var runningTask: Task<Void, Never>?

    private var localBranches: [Branch] {
        model.branches.filter { !$0.isRemote }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Push")
                .font(.headline)
                .gridProbe("pushTitle", area: "pushSheet")

            Form {
                Picker("Local Branch", selection: $selectedLocalBranch) {
                    ForEach(localBranches) { branch in
                        Text(branch.name).tag(branch.name)
                    }
                }
                .disabled(isRunning || localBranches.isEmpty)
                .onChange(of: selectedLocalBranch) { _, _ in
                    applyDefaultsForLocalBranch()
                }

                Picker("Remote", selection: $selectedRemote) {
                    ForEach(model.remotes) { remote in
                        Text(remote.name).tag(remote.name)
                    }
                }
                .disabled(isRunning || model.remotes.isEmpty)

                TextField("Remote Branch", text: $remoteBranch)
                    .disabled(isRunning)

                Toggle("Set as upstream", isOn: $setUpstream)
                    .disabled(isRunning)

                Toggle("Push all tags", isOn: $pushAllTags)
                    .disabled(isRunning)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Toggle("Force push (with lease)", isOn: $forceWithLease)
                        .disabled(isRunning)
                    if forceWithLease {
                        Label("Warning: Force push rewrites remote history.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(SemanticColor.warning)
                    }
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("pushForm", area: "pushSheet")

            if isRunning {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lastOutput.isEmpty ? "Pushing…" : lastOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .gridProbe("pushProgress", area: "pushSheet")
            }

            if isRejected {
                HStack(alignment: .center, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    Text(rejectedForce
                         ? "The remote branch has commits yours never included. Pull them first, so the force push doesn’t delete them."
                         : "Remote has commits you don't have. Pull first, or force push.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Pull…") {
                        onSwitchToPull()
                    }
                    .controlSize(.small)
                }
                .padding(Space.sm)
                .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .gridProbe("pushRejected", area: "pushSheet")
            }

            if let errorMessage, !isRejected {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("pushError", area: "pushSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    cancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Push") {
                    startPush()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || selectedLocalBranch.isEmpty || selectedRemote.isEmpty || remoteBranch.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .gridProbe("pushActions", area: "pushSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("pushSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if selectedLocalBranch.isEmpty {
                selectedLocalBranch = model.currentBranch?.name ?? localBranches.first?.name ?? ""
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
        errorMessage = nil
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
                errorMessage = msg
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
