import GitCore
import SwiftUI

struct ConflictDetailView: View {
    @Bindable var model: RepoModel
    let change: LocalChange

    @State private var fileState: ConflictFileState = .unknown
    @State private var isResolving = false
    @State private var toolError: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: Space.lg) {
                Image(systemName: fileState == .resolved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 40)) // grid: ok hero icon
                    .foregroundStyle(fileState == .resolved ? SemanticColor.added : SemanticColor.warning)

                VStack(spacing: Space.xs) {
                    Text(fileState == .resolved ? "Conflict Resolved" : "Unresolved Conflict")
                        .font(.title3.weight(.semibold))

                    Text(change.path)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: Space.sm) {
                    Text(change.conflictReason.marker)
                        .font(.caption.monospaced().weight(.bold))
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .foregroundStyle(SemanticColor.error)
                        .background(SemanticColor.badgeFill(for: SemanticColor.error), in: Capsule())

                    Text(change.conflictReason.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if let inProgress = model.inProgressState {
                    VStack(spacing: Space.sm) {
                        contextRow("Operation", value: inProgress.operation.title, monospaced: false)
                        Divider()
                        contextRow("Mine", value: inProgress.headLabel.isEmpty ? "HEAD" : inProgress.headLabel, monospaced: true)
                        Divider()
                        contextRow("Theirs", value: inProgress.sourceLabel.isEmpty ? "Incoming" : inProgress.sourceLabel, monospaced: true)
                    }
                    .padding(Space.md)
                    .frame(width: Layout.compactSheetWidth)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md).stroke(Surface.hairline, lineWidth: 1))
                }

                if fileState == .resolved {
                    Button("Stage Resolved File") {
                        Task { await model.stage([change]) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isResolving)
                } else {
                    HStack(spacing: Space.sm) {
                        Button("Use Theirs") {
                            resolve(side: .theirs)
                        }
                        .disabled(isResolving)
                        .help("Keep incoming changes and stage the file (--theirs)")

                        Button("Use Mine") {
                            resolve(side: .mine)
                        }
                        .disabled(isResolving)
                        .help("Keep local changes and stage the file (--ours)")

                        if fileState != .unmergedBinary, change.conflictReason.canUseMergeTool {
                            Button("Open Merge Tool") {
                                openMergeTool()
                            }
                            .buttonStyle(.glassProminent)
                            .disabled(isResolving)
                            .help("Open configured external merge tool")
                        }
                    }
                }

                if let toolError {
                    HStack(alignment: .top, spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticColor.error)
                        Text(toolError)
                            .font(.caption)
                            .foregroundStyle(SemanticColor.error)
                    }
                    .frame(maxWidth: Layout.sheetWidth)
                }
            }
            // Full width: a centered fixed-size card lands on odd points when the column width isn't a multiple of 8.
            .frame(maxWidth: .infinity)
            .gridProbe("conflictCard", area: "conflictDetail", edge: "center")

            Spacer()
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.editor)
        .gridArea("conflictDetail", inset: Space.margin)
        .onChange(of: change.path) { _, _ in toolError = nil }
        .task(id: "\(model.localChangesRevision)|\(change.path)") {
            guard let url = model.url else { return }
            let state = await ConflictCommand.queryFileState(change, in: url)
            if !Task.isCancelled { fileState = state }
        }
    }

    private func contextRow(_ label: String, value: String, monospaced: Bool) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout.weight(.medium))
        }
    }

    private func resolve(side: ConflictSide) {
        isResolving = true
        toolError = nil
        Task {
            await model.resolveConflict([change], side: side)
            isResolving = false
        }
    }

    private func openMergeTool() {
        isResolving = true
        toolError = nil
        Task {
            do {
                try await model.openExternalMergeTool(for: change)
            } catch {
                toolError = error.localizedDescription
            }
            isResolving = false
        }
    }
}
