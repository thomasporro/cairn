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
        SheetShell(
            title: "Initialize Repository",
            subtitle: "Create a new Git repository in “\(folder.lastPathComponent)”",
            symbol: "folder.badge.plus",
            gridArea: "initSheet",
            onCancel: { dismiss() }
        ) {
            SheetSection("Folder") {
                SheetRow("Location") {
                    Text(folder.path)
                        .font(.scaled(.callout).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder.path)
                }

                if !reason.isEmpty {
                    SheetRowDivider()
                    Text(reason)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
            Button("Initialize") { Task { await initialize() } }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
        }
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
