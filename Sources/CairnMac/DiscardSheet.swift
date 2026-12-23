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

    private var sectionTitle: String {
        changes.count == 1 ? "Affected File" : "Affected Files (\(changes.count))"
    }

    var body: some View {
        SheetShell(
            title: title,
            subtitle: AppSettings.shared.value.recoveryEnabled
                ? "Uncommitted changes will be removed from your files."
                : "Uncommitted changes will be permanently lost.",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "discardSheet",
            onCancel: onCancel
        ) {
            SheetSection(sectionTitle) {
                VStack(alignment: .leading, spacing: 0) {
                    let listed = Array(changes.prefix(Self.maxListedFiles))
                    ForEach(Array(listed.enumerated()), id: \.element.id) { index, change in
                        if index > 0 {
                            SheetRowDivider()
                        }
                        discardFileRow(change)
                    }
                    if changes.count > Self.maxListedFiles {
                        SheetRowDivider()
                        Text("and \(changes.count - Self.maxListedFiles) more files")
                            .font(.scaled(.caption))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.sm)
                    }
                }
            }
            if AppSettings.shared.value.recoveryEnabled {
                SheetBanner(kind: .info, message: RecoveryCopy.keptNote(days: AppSettings.shared.value.recoveryDays))
            }
        } footer: {
            Spacer()

            Button("Cancel", role: .cancel) {
                onCancel()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)

            Button("Discard Changes", role: .destructive) {
                onDiscard()
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(.red)
            .sheetKey(.confirmDeletion)
        }
    }

    private func discardFileRow(_ change: LocalChange) -> some View {
        let state = change.workTree != .none ? change.workTree : change.index
        let color = badgeColor(for: state)
        return HStack(spacing: Space.sm) {
            Text(state.badge)
                .font(.scaled(.caption).monospaced().bold())
                .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                .background(
                    SemanticColor.badgeFill(for: color),
                    in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                )
                .foregroundStyle(color)

            Text(change.path)
                .font(.scaled(.callout, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(change.path)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
    }

    private func badgeColor(for state: ChangeState) -> Color {
        switch state {
        case .added: SemanticColor.added
        case .deleted: SemanticColor.deleted
        case .modified, .typeChanged: SemanticColor.modified
        case .renamed, .copied: SemanticColor.renamed
        case .untracked: SemanticColor.untracked
        case .conflicted: SemanticColor.warning
        case .none: .secondary
        }
    }
}
