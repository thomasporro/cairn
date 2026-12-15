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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Cleanup Repository")
                .font(.headline)
                .gridProbe("cleanupTitle", area: "cleanupSheet")

            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Pack objects and prune unreachable data in “\(repoName)”.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("git gc --prune=now")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Surface.hairline, lineWidth: 1))
            }
            .gridProbe("cleanupMessage", area: "cleanupSheet")

            if isRunning {
                HStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text(lastOutput.isEmpty ? "Cleaning up repository…" : lastOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .gridProbe("cleanupProgress", area: "cleanupSheet")
            }

            if isCompleted {
                Label("Repository cleanup completed.", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(SemanticColor.added)
                    .gridProbe("cleanupCompleted", area: "cleanupSheet")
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
                .gridProbe("cleanupError", area: "cleanupSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                if isCompleted {
                    Button("Done") {
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) {
                        cancel()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Clean Up") {
                        startCleanup()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning || model.url == nil)
                }
            }
            .gridProbe("cleanupActions", area: "cleanupSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("cleanupSheet", inset: Space.margin)
        .noInitialFocus()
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
