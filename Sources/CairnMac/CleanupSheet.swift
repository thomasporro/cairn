import GitCore
import SwiftUI

/// Runs `git gc --prune=now` for the active repository with live progress, completion, and error feedback.
struct CleanupSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var isCompleted = false
    @State private var lastOutput = ""
    @State private var errorMessage: String?
    @State private var runningTask: Task<Void, Never>?

    private var repoName: String {
        model.url?.lastPathComponent ?? "this repository"
    }

    var body: some View {
        SheetShell(
            title: "Cleanup Repository",
            subtitle: "Pack objects and prune unreachable data in “\(repoName)”",
            symbol: "sparkles.rectangle.stack.fill",
            gridArea: "cleanupSheet",
            onCancel: cancel
        ) {
            SheetSection("Command") {
                Text("git gc --prune=now")
                    .font(.scaled(.callout).monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
            }

            if isRunning {
                SheetProgressStrip(text: lastOutput.isEmpty ? "Cleaning up repository…" : lastOutput)
            }

            if isCompleted {
                SheetBanner(kind: .info, message: "Repository cleanup completed.")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            if isCompleted {
                Button("Done") {
                    onDismiss()
                }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) {
                    cancel()
                }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)

                Button("Clean Up") {
                    startCleanup()
                }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || model.url == nil)
            }
        }
        .onDisappear {
            runningTask?.cancel()
        }
    }

    private func startCleanup() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        isCompleted = false
        errorMessage = nil
        lastOutput = ""

        runningTask = Task {
            do {
                try await model.withWatcherSuspended {
                    try await GCCommand.run(in: url) { line in
                        Task { @MainActor in
                            lastOutput = line
                        }
                    }
                }
                await model.reload()
                isRunning = false
                isCompleted = true
                runningTask = nil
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
