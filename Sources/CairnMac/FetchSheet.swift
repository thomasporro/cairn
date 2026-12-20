import GitCore
import SwiftUI

struct FetchSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var selectedRemote: String = ""
    @State private var fetchAllRemotes = false
    @State private var prune = false
    @State private var noTags = false
    @State private var skipsSheet = false
    @State private var isRunning = false
    @State private var lastOutput = ""
    @State private var errorMessage: String?
    @State private var runningTask: Task<Void, Never>?

    var body: some View {
        SheetShell(
            title: "Fetch Remote Changes",
            subtitle: "Download updates from remote repositories without merging",
            symbol: "arrow.down.circle.fill",
            gridArea: "fetchSheet",
            onCancel: cancel
        ) {
            SheetSection("Source") {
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
                    .disabled(fetchAllRemotes || isRunning || model.remotes.isEmpty)
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Fetch all remotes",
                    isOn: $fetchAllRemotes,
                    disabled: isRunning
                )
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Prune deleted remote branches",
                    subtitle: "Remove stale remote-tracking references",
                    isOn: $prune,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Don’t fetch tags",
                    isOn: $noTags,
                    disabled: isRunning
                )
            }

            SheetSection("Next Time") {
                SheetToggleRow(
                    "Save these options and skip this sheet",
                    subtitle: "Only for this repository. Change it in Settings > Repositories, or Option-click Fetch.",
                    isOn: $skipsSheet,
                    disabled: isRunning
                )
            }

            if isRunning {
                SheetProgressStrip(text: lastOutput.isEmpty ? "Fetching…" : lastOutput)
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

            Button("Fetch") {
                startFetch()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning || (!fetchAllRemotes && selectedRemote.isEmpty))
        }
        .onAppear {
            if selectedRemote.isEmpty {
                selectedRemote = model.savedFetch?.remote ?? model.defaultRemoteName
                if let saved = model.savedFetch {
                    fetchAllRemotes = saved.remote == nil
                    prune = saved.prune
                    noTags = saved.noTags
                    skipsSheet = true
                }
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
        let remotes = model.remotes.filter { remote == nil || $0.name == remote }
        let shouldPrune = prune
        let skipTags = noTags
        let saved = skipsSheet ? FetchOptions(remote: remote, prune: prune, noTags: noTags) : nil

        runningTask = Task {
            do {
                try await model.withWatcherSuspended {
                    try await FetchCommand.fetchAll(
                        remotes,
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
                model.fetchFinished()
                model.saveFetchOptions(saved)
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
