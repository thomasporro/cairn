import GitCore
import SwiftUI

struct ConflictDetailView: View {
    @Bindable var model: RepoModel
    let change: LocalChange

    @State private var fileState: ConflictFileState = .unknown
    @State private var isResolving = false
    @State private var toolError: String?
    @State private var hasMergeTool = false
    @State private var sides: (mine: ConflictSideLabel, theirs: ConflictSideLabel)?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: Space.lg) {
                Image(systemName: fileState == .resolved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: Zoom.pt(40))) // grid: ok hero icon
                    .foregroundStyle(fileState == .resolved ? SemanticColor.added : SemanticColor.warning)

                VStack(spacing: Space.xs) {
                    Text(fileState == .resolved ? "Conflict Resolved" : "Unresolved Conflict")
                        .font(.scaled(.title3).weight(.semibold))

                    Text(change.path)
                        .font(.scaled(.callout).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: Space.sm) {
                    Text(change.conflictReason.marker)
                        .font(.scaled(.caption).monospaced().weight(.bold))
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .foregroundStyle(SemanticColor.error)
                        .background(SemanticColor.badgeFill(for: SemanticColor.error), in: Capsule())

                    Text(change.conflictReason.description)
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                }

                if let sides {
                    VStack(spacing: Space.sm) {
                        if let operation = model.inProgressState?.operation {
                            contextRow("Operation", value: operation.title)
                            Divider()
                        }
                        contextRow(model.conflictSideNames.mine, value: sides.mine.name, detail: sides.mine.subject)
                        Divider()
                        contextRow(model.conflictSideNames.theirs, value: sides.theirs.name, detail: sides.theirs.subject)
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
                    .zoomedButtonStyle(.glassProminent)
                    .disabled(isResolving)
                } else {
                    if fileState != .unmergedBinary, change.conflictReason.canUseMergeTool {
                        HStack(spacing: Space.sm) {
                            // Only when an app is set up: without one the button only led to an error.
                            if hasMergeTool {
                                Button("Open Merge Tool") {
                                    openMergeTool()
                                }
                                .help("Open the file in your merge app (Settings > Tools)")
                            }

                            if fileState == .unmergedText {
                                Button("Resolve Conflicts…") {
                                    model.activeSheet = .resolveConflicts(change)
                                }
                                .zoomedButtonStyle(.glassProminent)
                                .help("Choose \(model.conflictSideNames.mine), \(model.conflictSideNames.theirs) or both for each conflict in this file")
                            }
                        }
                        .disabled(isResolving)
                    }

                    HStack(spacing: Space.sm) {
                        Button("Use \(model.conflictSideNames.theirs)") {
                            resolve(side: .theirs)
                        }
                        .help(model.conflictSideNames == .stash
                            ? "Keep your stashed changes and stage the file (--theirs)"
                            : "Keep incoming changes and stage the file (--theirs)")

                        Button("Use \(model.conflictSideNames.mine)") {
                            resolve(side: .mine)
                        }
                        .help(model.conflictSideNames == .stash
                            ? "Keep the branch’s version and stage the file (--ours)"
                            : "Keep local changes and stage the file (--ours)")
                    }
                    .disabled(isResolving)
                }

                if let toolError {
                    HStack(alignment: .top, spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticColor.error)
                        Text(toolError)
                            .font(.scaled(.callout))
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
            let labels = await model.conflictSideLabels()
            let tool = await ConflictCommand.configuredMergeTool(in: url)
            if !Task.isCancelled {
                fileState = state
                sides = labels
                hasMergeTool = !tool.isEmpty
                    || !AppSettings.shared.value.mergeToolCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    private func contextRow(_ label: String, value: String, detail: String = "") -> some View {
        HStack(spacing: Space.sm) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.lg)
            Text(value)
                .fontWeight(.medium)
                .layoutPriority(1)
            if !detail.isEmpty {
                Text(detail)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.scaled(.callout))
        .lineLimit(1)
        .help(detail)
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
