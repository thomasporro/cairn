import AppKit
import GitCore
import SwiftUI

/// Accent bar on the hunk the last jump landed on.
private struct ActiveHunkMark: View {
    let isActive: Bool

    var body: some View {
        if isActive {
            Palette.accent
                .frame(width: Space.xs)
                .accessibilityHidden(true)
        }
    }
}

/// Copy and Copy as Patch on diff lines (C# `TextDiffView` Copy / CopyAsPatch).
struct DiffLineMenu: View {
    let diff: TextDiff
    let path: String
    /// Indices into `diff.lines`: the selected lines, or the line under the pointer.
    let indices: Set<Int>
    var comments: DiffLineComments?

    var body: some View {
        if let comments, let id = indices.first.map({ diff.lines[$0].id }), comments.commentable.contains(id) {
            Button("Comment on Line…") { comments.start(id, id) }.keyboardShortcut(.commentOnLine)
            Divider()
        }
        let sorted = indices.sorted().filter { diff.lines.indices.contains($0) }
        let changed = Set(sorted.filter { [.added, .deleted].contains(diff.lines[$0].type) })
        Button("Copy") {
            copy(sorted.map { diff.lines[$0].content }.joined(separator: "\n"))
        }
        Button("Copy as Patch") {
            if let patch = PatchGenerator.generate(path: path, diff: diff, selectedLineIndices: changed, revert: false) {
                copy(String(decoding: patch, as: UTF8.self))
            }
        }
        .disabled(changed.isEmpty)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The selection when the line under the pointer is in it; a hunk header stands for its changed lines.
    static func indices(at index: Int, selected: Set<Int>, hunk: DiffHunk?) -> Set<Int> {
        if selected.contains(index) { return selected }
        if let hunk { return hunk.changedLineIndices }
        return [index]
    }
}

struct UnifiedDiffBody: View {
    let diff: TextDiff
    let path: String
    let highlightedLines: [Int: AttributedString]
    let matchingLineIndices: Set<Int>
    let activeMatchLineIndex: Int?
    let hunkJump: HunkJump?
    let place: HunkJump?
    let viewport: DiffViewport
    let patchContext: (change: LocalChange, isStaged: Bool)?
    @Binding var selectedLineIndices: Set<Int>
    @Binding var lastClickedIndex: Int?
    let isApplying: Bool
    let onApplyHunk: (Set<Int>, PatchApplyMode) -> Void
    var comments: DiffLineComments?
    @State private var frames = DiffLineFrames()
    @State private var commentDrag: Set<Int> = []

    private var hunksByIndicator: [Int: DiffHunk] {
        Dictionary(uniqueKeysWithValues: PatchGenerator.hunks(in: diff).map { ($0.indicatorIndex, $0) })
    }

    private var lineNumberWidth: CGFloat {
        let digits = max(3, String(diff.maxLineNumber).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    var body: some View {
        let hunkMap = hunksByIndicator
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        comments?.top(width: geo.size.width)
                        ForEach(Array(diff.lines.enumerated()), id: \.element.id) { index, line in
                            let hunk = line.type == .indicator ? hunkMap[index] : nil
                            let isSelectable = patchContext != nil && (line.type == .added || line.type == .deleted)
                            VStack(alignment: .leading, spacing: 0) { UnifiedDiffLineRow(
                                line: line,
                                highlightedContent: highlightedLines[line.id],
                                lineNumberWidth: lineNumberWidth,
                                isSelected: selectedLineIndices.contains(index),
                                isSearchMatch: matchingLineIndices.contains(index),
                                isActiveSearchMatch: activeMatchLineIndex == index,
                                isSelectable: isSelectable,
                                showSelectionGutter: patchContext != nil,
                                isStaged: patchContext?.isStaged ?? false,
                                canPatchHunk: patchContext != nil && hunk != nil && !(hunk?.changedLineIndices.isEmpty ?? true),
                                isApplying: isApplying,
                                onToggleSelect: {
                                    toggleLineSelection(at: index)
                                },
                                onApplyHunk: { mode in
                                    if let hunk {
                                        onApplyHunk(hunk.changedLineIndices, mode)
                                    }
                                }
                            )
                            .overlay(alignment: .leading) { ActiveHunkMark(isActive: hunkJump?.row == index) }
                            .commentGutter(line, comments, width: 2 * lineNumberWidth + Space.xs, frames: frames, drag: $commentDrag)
                            .contextMenu {
                                DiffLineMenu(
                                    diff: diff, path: path,
                                    indices: DiffLineMenu.indices(at: index, selected: selectedLineIndices, hunk: hunk),
                                    comments: comments
                                )
                            }
                            comments?.below([line.id], width: geo.size.width) }
                            .id(index)
                        }
                    }
                    .coordinateSpace(name: DiffLineFrames.space)
                    .scrollTargetLayout()
                    .frame(minWidth: max(geo.size.width, Layout.diffMinWidth),
                           minHeight: geo.size.height,
                           alignment: .topLeading)
                }
                .defaultScrollAnchor(.topLeading)
                .onScrollTargetVisibilityChange(idType: Int.self) { viewport.update($0) }
                .onChange(of: activeMatchLineIndex) { _, target in
                    if let target {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: place, initial: true) { _, place in
                    if let place { proxy.scrollTo(place.row, anchor: .topLeading) }
                }
                .task(id: place) { if let place { await proxy.keepPlace(place, in: viewport) } }
                .onChange(of: hunkJump) { _, jump in
                    if let jump {
                        proxy.scrollTo(jump.row, anchor: .topLeading)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .background(Surface.editor)
    }

    private func toggleLineSelection(at index: Int) {
        let shiftDown = NSEvent.modifierFlags.contains(.shift)
        if shiftDown, let anchor = lastClickedIndex {
            let low = min(anchor, index)
            let high = max(anchor, index)
            for idx in low...high {
                let t = diff.lines[idx].type
                if t == .added || t == .deleted {
                    selectedLineIndices.insert(idx)
                }
            }
        } else if selectedLineIndices.contains(index) {
            selectedLineIndices.remove(index)
        } else {
            selectedLineIndices.insert(index)
        }
        lastClickedIndex = index
    }
}

private extension ScrollViewProxy {
    /// Again until the row is at the top. With the pointer over the diff, a scroll in the update that changes the
    /// number of lines is lost, and one into rows that were never drawn lands a few rows off, by their guessed height.
    @MainActor func keepPlace(_ place: HunkJump, in viewport: DiffViewport) async {
        for attempt in 0..<4 {
            if attempt > 0, viewport.visibleRows?.lowerBound == place.row { return }
            scrollTo(place.row, anchor: .topLeading)
            // Two frames, for the layout to report the rows on screen. Cancelled by a newer place.
            guard (try? await Task.sleep(for: .milliseconds(32))) != nil else { return }
        }
    }
}

private struct UnifiedDiffLineRow: View {
    let line: TextDiffLine
    let highlightedContent: AttributedString?
    let lineNumberWidth: CGFloat
    let isSelected: Bool
    let isSearchMatch: Bool
    let isActiveSearchMatch: Bool
    let isSelectable: Bool
    let showSelectionGutter: Bool
    let isStaged: Bool
    let canPatchHunk: Bool
    let isApplying: Bool
    let onToggleSelect: () -> Void
    let onApplyHunk: (PatchApplyMode) -> Void

    var body: some View {
        HStack(spacing: 0) {
            if showSelectionGutter {
                Rectangle()
                    .fill(isSelected ? Palette.accent : .clear)
                    .frame(width: Space.xs)
            }

            Text(line.oldLineText)
                .frame(width: lineNumberWidth, alignment: .trailing)
                .padding(.trailing, Space.xs)
                .foregroundStyle(.secondary)

            Text(line.newLineText)
                .frame(width: lineNumberWidth, alignment: .trailing)
                .padding(.trailing, Space.sm)
                .foregroundStyle(.secondary)

            Text(line.gutterSymbol)
                .frame(width: Layout.diffGutterWidth, alignment: .center)
                .foregroundStyle(gutterColor)

            if line.type == .indicator {
                Text(line.content.isEmpty ? " " : line.content)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else if let highlightedContent {
                Text(highlightedContent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(line.content.isEmpty ? " " : line.content)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            if line.noNewLineEndOfFile {
                Text("⏎ No newline at end of file")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Space.sm)
            }

            Spacer(minLength: Space.lg)

            if canPatchHunk {
                HStack(spacing: Space.xs) {
                    if isStaged {
                        Button("Unstage Hunk") {
                            onApplyHunk(.unstage)
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                        .disabled(isApplying)
                    } else {
                        Button("Stage Hunk") {
                            onApplyHunk(.stage)
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                        .disabled(isApplying)

                        Button("Discard Hunk", role: .destructive) {
                            onApplyHunk(.discard)
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                        .disabled(isApplying)
                    }
                }
                .padding(.trailing, Space.sm)
            }
        }
        .font(AppSettings.shared.codeFont)
        .padding(.vertical, 1)
        .background(backgroundColor)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectable {
                onToggleSelect()
            }
        }
    }

    private var gutterColor: Color {
        switch line.type {
        case .added: SemanticColor.added
        case .deleted: SemanticColor.deleted
        default: .secondary
        }
    }

    private var backgroundColor: Color {
        if isActiveSearchMatch {
            return Surface.warningFill
        }
        if isSearchMatch {
            return Surface.refFill
        }
        if isSelected {
            return Surface.refFill
        }
        switch line.type {
        case .added: return Surface.diffAddedFill
        case .deleted: return Surface.diffDeletedFill
        case .indicator: return Surface.diffIndicatorFill
        default: return .clear
        }
    }
}

struct SideBySideDiffBody: View {
    let diff: TextDiff
    let path: String
    let rows: [SideBySideRow]
    let highlightedLines: [Int: AttributedString]
    let matchingRowIndices: Set<Int>
    let activeMatchRowIndex: Int?
    let hunkJump: HunkJump?
    let place: HunkJump?
    let viewport: DiffViewport
    var comments: DiffLineComments?
    @State private var frames = DiffLineFrames()
    @State private var commentDrag: Set<Int> = []

    private var lineNumberWidth: CGFloat {
        let digits = max(3, String(diff.maxLineNumber).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    comments?.top()
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let isActive = activeMatchRowIndex == index
                        let isMatch = matchingRowIndices.contains(index)
                        if row.old?.type == .indicator {
                            HStack {
                                Text(row.old?.content ?? "")
                                    .font(AppSettings.shared.codeFont)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, Space.sm)
                                    .padding(.vertical, 2)
                                Spacer()
                            }
                            .background(isActive ? Surface.warningFill : Surface.diffIndicatorFill)
                            .overlay(alignment: .leading) { ActiveHunkMark(isActive: hunkJump?.row == index) }
                            .id(index)
                        } else {
                            VStack(alignment: .leading, spacing: 0) { HStack(spacing: 0) {
                                sideCell(line: row.old, isNewSide: false, isMatch: isMatch, isActiveMatch: isActive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .commentGutter(row.old, comments, width: lineNumberWidth, frames: frames, drag: $commentDrag)
                                    .contextMenu { lineMenu(row.old) }
                                Divider()
                                sideCell(line: row.new, isNewSide: true, isMatch: isMatch, isActiveMatch: isActive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .commentGutter(row.new, comments, width: lineNumberWidth, frames: frames, drag: $commentDrag)
                                    .contextMenu { lineMenu(row.new) }
                            }
                            comments?.below([row.old?.id, row.new?.id]) }
                            .id(index)
                        }
                    }
                }
                .coordinateSpace(name: DiffLineFrames.space)
                .scrollTargetLayout()
            }
            .onScrollTargetVisibilityChange(idType: Int.self) { viewport.update($0) }
            .onChange(of: activeMatchRowIndex) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .onChange(of: place, initial: true) { _, place in
                if let place { proxy.scrollTo(place.row, anchor: .topLeading) }
            }
            .task(id: place) { if let place { await proxy.keepPlace(place, in: viewport) } }
            .onChange(of: hunkJump) { _, jump in
                if let jump {
                    proxy.scrollTo(jump.row, anchor: .topLeading)
                }
            }
        }
        .textSelection(.enabled)
        .background(Surface.editor)
    }

    @ViewBuilder
    private func lineMenu(_ line: TextDiffLine?) -> some View {
        if let line, let index = diff.lines.firstIndex(where: { $0.id == line.id }) {
            DiffLineMenu(diff: diff, path: path, indices: [index], comments: comments)
        }
    }

    private func sideCell(line: TextDiffLine?, isNewSide: Bool, isMatch: Bool, isActiveMatch: Bool) -> some View {
        HStack(spacing: 0) {
            let numText = line.map { isNewSide ? $0.newLineText : $0.oldLineText } ?? ""
            Text(numText)
                .frame(width: lineNumberWidth, alignment: .trailing)
                .padding(.trailing, Space.sm)
                .foregroundStyle(.secondary)

            Text(line?.gutterSymbol ?? "")
                .frame(width: Layout.diffGutterWidth, alignment: .center)
                .foregroundStyle(gutterColor(for: line?.type))

            if let line, let highlighted = highlightedLines[line.id] {
                Text(highlighted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text((line?.content).flatMap { $0.isEmpty ? " " : $0 } ?? " ")
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if line?.noNewLineEndOfFile == true {
                Text("⏎")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Space.xs)
                    .help("No newline at end of file")
            }

            Spacer(minLength: Space.xs)
        }
        .font(AppSettings.shared.codeFont)
        .padding(.vertical, 1)
        .background(isActiveMatch ? Surface.warningFill : (isMatch ? Surface.refFill : cellBackground(for: line?.type)))
    }

    private func gutterColor(for type: TextDiffLineType?) -> Color {
        switch type {
        case .added: SemanticColor.added
        case .deleted: SemanticColor.deleted
        default: .secondary
        }
    }

    private func cellBackground(for type: TextDiffLineType?) -> Color {
        switch type {
        case .added: Surface.diffAddedFill
        case .deleted: Surface.diffDeletedFill
        case nil, .some(.none): Surface.diffEmptyFill
        default: .clear
        }
    }
}
