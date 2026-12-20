import GitCore
import SwiftUI

/// The two objects behind a changed Git LFS pointer (C# `Views/DiffView.axaml`, `m:LFSDiff`).
struct LFSDiffView: View {
    let diff: LFSDiff

    private var title: String {
        if diff.oldOid.isEmpty { return "Git LFS Object Added" }
        if diff.newOid.isEmpty { return "Git LFS Object Removed" }
        return "Git LFS Object Changed"
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "externaldrive")
        } description: {
            Text(SizeChange.text(
                old: diff.oldOid.isEmpty ? nil : diff.oldSize,
                new: diff.newOid.isEmpty ? nil : diff.newSize
            ))
            .monospacedDigit()
        } actions: {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                if !diff.oldOid.isEmpty { row("Old", oid: diff.oldOid) }
                if !diff.newOid.isEmpty { row("New", oid: diff.newOid) }
            }
            .frame(maxWidth: Layout.lfsDiffMaxWidth)
        }
        .zoomedEmptyState()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ side: String, oid: String) -> some View {
        GridRow {
            Text(side)
                .font(.scaled(.callout))
                .foregroundStyle(.secondary)
            Text(oid)
                .font(.scaled(.callout).monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help("sha256:\(oid)")
            CopyButton(title: "Copy \(side) OID", text: oid)
        }
    }
}
