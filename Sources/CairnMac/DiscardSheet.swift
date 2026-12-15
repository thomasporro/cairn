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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(SemanticColor.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text("You can't undo this action.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .gridProbe("discardHeader", area: "discardSheet")

            VStack(alignment: .leading, spacing: Space.xs) {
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
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
            .gridProbe("discardList", area: "discardSheet")

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Discard", role: .destructive) {
                    onDiscard()
                }
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.defaultAction)
            }
            .gridProbe("discardActions", area: "discardSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("discardSheet", inset: Space.margin)
        .noInitialFocus()
        .onExitCommand {
            onCancel()
        }
    }
}
