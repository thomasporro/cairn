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
    @State private var runningTask: Task<Void, Never>?

    private var localBranches: [Branch] {
        model.branches.filter { !$0.isRemote }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Push")
                .font(.headline)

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

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Force push (with lease)", isOn: $forceWithLease)
                        .disabled(isRunning)
                    if forceWithLease {
                        Label("Warning: Force push rewrites remote history.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)

            if isRunning {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lastOutput.isEmpty ? "Pushing…" : lastOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if isRejected {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Remote has commits you don't have. Pull first, or force push.")
                        .font(.caption)
                    Spacer()
                    Button("Pull…") {
                        onSwitchToPull()
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if let errorMessage, !isRejected {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    cancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Push") {
                    startPush()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || selectedLocalBranch.isEmpty || selectedRemote.isEmpty || remoteBranch.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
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
