import GitCore
import SwiftUI

/// Shown when the picked folder is not a repository: initialize it, then open it.
struct InitSheet: View {
    var launcher: LauncherModel
    let folder: URL
    let reason: String
    @Environment(\.dismiss) private var dismiss
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Initialize Repository")
                .font(.headline)
                .gridProbe("initTitle", area: "initSheet")

            VStack(alignment: .leading, spacing: Space.sm) {
                Text("“\(folder.lastPathComponent)” is not a Git repository. Create an empty repository in this folder?")
                    .fixedSize(horizontal: false, vertical: true)
                Text(folder.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.path)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .gridProbe("initMessage", area: "initSheet")

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(SemanticColor.error)
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Initialize") { Task { await initialize() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning)
            }
            .gridProbe("initActions", area: "initSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("initSheet", inset: Space.margin)
    }

    private func initialize() async {
        isRunning = true
        defer { isRunning = false }
        do {
            try await InitCommand.initialize(at: folder)
            dismiss()
            launcher.open(folder)
        } catch {
            errorMessage = "\(error)"
        }
    }
}
