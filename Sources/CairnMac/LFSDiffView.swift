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
        VStack(spacing: Space.lg) {
            Label(title, systemImage: "externaldrive")
                .font(.headline)
                .foregroundStyle(.secondary)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                if !diff.oldOid.isEmpty { row("Old", oid: diff.oldOid, size: diff.oldSize) }
                if !diff.newOid.isEmpty { row("New", oid: diff.newOid, size: diff.newSize) }
            }
            .padding(Space.md)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
            .frame(maxWidth: Layout.lfsDiffMaxWidth)
            .gridProbe("lfsObjects", area: "lfsDiff", edge: nil)
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gridArea("lfsDiff", inset: Space.margin)
    }

    private func row(_ side: String, oid: String, size: Int64) -> some View {
        GridRow {
            Text(side)
                .foregroundStyle(.secondary)
            Text(size, format: .byteCount(style: .file))
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .fixedSize()
            Text(oid)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help("sha256:\(oid)")
            CopyButton(title: "Copy \(side) OID", text: oid)
        }
    }
}
