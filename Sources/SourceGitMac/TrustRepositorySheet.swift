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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(SemanticColor.warning)
                Text("Untrusted Repository")
                    .font(.headline)
            }
            .gridProbe("trustTitle", area: "trustRepoSheet")

            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Git refused to open “\(folder.lastPathComponent)” because it is owned by another user.")
                    .fixedSize(horizontal: false, vertical: true)

                Text(folder.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.path)

                if !reason.isEmpty {
                    HStack(alignment: .top, spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticColor.warning)
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Surface.warningFill, in: RoundedRectangle(cornerRadius: Radius.xs))
                }

                Text("Trusting adds this path to your global Git configuration:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.xs)

                Text(commandPreview)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(commandPreview)
                    .padding(Space.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(Surface.hairline, lineWidth: 1))
            }
            .gridProbe("trustMessage", area: "trustRepoSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("trustError", area: "trustRepoSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Trust Repository") { Task { await trustAndOpen() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning)
            }
            .gridProbe("trustActions", area: "trustRepoSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("trustRepoSheet", inset: Space.margin)
        .noInitialFocus()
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
