import GitCore
import SwiftUI

struct FetchSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var selectedRemote: String = ""
    @State private var fetchAllRemotes = false
    @State private var prune = false
    @State private var noTags = false
    @State private var isRunning = false
    @State private var lastOutput = ""
    @State private var errorMessage: String?
    @State private var runningTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Fetch Remote Changes")
                .font(.headline)
                .gridProbe("fetchTitle", area: "fetchSheet")

            Form {
                Picker("Remote", selection: $selectedRemote) {
                    ForEach(model.remotes) { remote in
                        Text(remote.name).tag(remote.name)
                    }
                }
                .disabled(fetchAllRemotes || isRunning || model.remotes.isEmpty)

                Toggle("Fetch all remotes", isOn: $fetchAllRemotes)
                    .disabled(isRunning)
                Toggle("Prune deleted remote branches", isOn: $prune)
                    .disabled(isRunning)
                Toggle("Don't fetch tags", isOn: $noTags)
                    .disabled(isRunning)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("fetchForm", area: "fetchSheet")

            if isRunning {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lastOutput.isEmpty ? "Fetching…" : lastOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .gridProbe("fetchProgress", area: "fetchSheet")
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
                .gridProbe("fetchError", area: "fetchSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    cancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Fetch") {
                    startFetch()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || (!fetchAllRemotes && selectedRemote.isEmpty))
            }
            .gridProbe("fetchActions", area: "fetchSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("fetchSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if selectedRemote.isEmpty {
                selectedRemote = model.defaultRemoteName
            }
        }
        .onDisappear {
            runningTask?.cancel()
        }
    }

    private func startFetch() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        lastOutput = ""

        let remote = fetchAllRemotes ? nil : selectedRemote
        let all = fetchAllRemotes
        let shouldPrune = prune
        let skipTags = noTags

        runningTask = Task {
            do {
                try await model.withWatcherSuspended {
                    try await FetchCommand.fetch(
                        remote: remote,
                        allRemotes: all,
                        prune: shouldPrune,
                        noTags: skipTags,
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
                errorMessage = "\(error)"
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
