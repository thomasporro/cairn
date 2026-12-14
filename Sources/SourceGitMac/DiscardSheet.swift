import GitCore
import SwiftUI

struct DiscardSheet: View {
    let changes: [LocalChange]
    let onDiscard: () -> Void
    let onCancel: () -> Void

    private static let maxListedFiles = 10

    private var title: String {
        changes.count == 1
            ? "Discard Changes to 1 File?"
            : "Discard Changes to \(changes.count) Files?"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text("You can't undo this action.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(changes.prefix(Self.maxListedFiles)) { change in
                    Text(change.path)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(change.path)
                }
                if changes.count > Self.maxListedFiles {
                    Text("and \(changes.count - Self.maxListedFiles) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button("Discard", role: .destructive) {
                    onDiscard()
                }
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onExitCommand {
            onCancel()
        }
    }
}
