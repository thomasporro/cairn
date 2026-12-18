import GitCore
import SwiftUI

/// Shown when Git refuses to open a repository due to dubious ownership (`safe.directory`).
struct TrustRepositorySheet: View {
    var launcher: LauncherModel
    let folder: URL
    let safeDirectory: String
    let reason: String

    @Environment(\.dismiss) private var dismiss
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var commandPreview: String {
        "git config --global --add safe.directory \(safeDirectory)"
    }

    var body: some View {
        SheetShell(
            title: "Untrusted Repository",
            subtitle: "“\(folder.lastPathComponent)” is owned by another user",
            symbol: "exclamationmark.shield.fill",
            tone: .warning,
            gridArea: "trustRepoSheet",
            onCancel: { dismiss() }
        ) {
            SheetSection("Repository") {
                SheetRow("Location") {
                    Text(folder.path)
                        .font(.scaled(.callout).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder.path)
                }
            }

            if !reason.isEmpty {
                SheetBanner(kind: .warning, message: reason)
            }

            SheetSection("Global Git Configuration") {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Trusting adds this path to your global safe directories:")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                    Text(commandPreview)
                        .font(.scaled(.caption).monospaced())
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(commandPreview)
                        .padding(Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                }
                .padding(Space.md)
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
            Button("Trust Repository") { Task { await trustAndOpen() } }
                .zoomedButtonStyle(.glassProminent)
                .tint(SemanticColor.warning)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
        }
    }

    private func trustAndOpen() async {
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await SafeDirectoryCommand.add(
                directory: safeDirectory,
                globalFile: AppSettings.shared.globalGitConfig
            )
            switch await InitCommand.repositoryRoot(of: folder) {
            case .success(let root):
                dismiss()
                launcher.open(root)
            case .failure(let error):
                errorMessage = error.message
            }
        } catch {
            errorMessage = "\(error)"
        }
    }
}
