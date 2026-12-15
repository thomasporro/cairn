import AppKit
import GitCore
import SwiftUI

struct DiffView: View {
    let target: DiffTarget?
    let repoURL: URL?
    @Binding var sideBySide: Bool
    var findModel: RepoModel? = nil
    var onWorkingCopyChanged: (() -> Void)? = nil

    @State private var result: DiffResult?
    @State private var sideBySideRows: [SideBySideRow] = []
    @State private var highlightedLines: [Int: AttributedString] = [:]
    @State private var showLoading = false
    @State private var showWhitespaceChanges = true
    @State private var allowLarge = false
    @State private var selectedLineIndices: Set<Int> = []
    @State private var lastClickedIndex: Int?
    @State private var isApplyingPatch = false
    @State private var patchError: String?
    @State private var reloadNonce = 0
    @State private var localIsFinding = false
    @State private var localFindQuery = ""
    @State private var localFindCaseSensitive = false
    @State private var currentMatchCursor = 0
    @FocusState private var findFieldFocused: Bool

    private var isFinding: Bool {
        get { findModel?.isFindingInDiff ?? localIsFinding }
    }

    private var findQueryBinding: Binding<String> {
        if let findModel {
            return Binding(
                get: { findModel.diffFindQuery },
                set: { findModel.diffFindQuery = $0 }
            )
        }
        return $localFindQuery
    }

    private var findCaseSensitiveBinding: Binding<Bool> {
        if let findModel {
            return Binding(
                get: { findModel.diffFindCaseSensitive },
                set: { findModel.diffFindCaseSensitive = $0 }
            )
        }
        return $localFindCaseSensitive
    }

    private var activeFindQuery: String {
        findModel?.diffFindQuery ?? localFindQuery
    }

    private var activeFindCaseSensitive: Bool {
        findModel?.diffFindCaseSensitive ?? localFindCaseSensitive
    }

    private var matchIndices: [Int] {
        guard isFinding, !activeFindQuery.isEmpty, let textDiff = result?.textDiff else { return [] }
        if sideBySide {
            return DiffSearch.matchingSideBySideRowIndices(
                in: sideBySideRows,
                query: activeFindQuery,
                caseSensitive: activeFindCaseSensitive
            )
        }
        return DiffSearch.matchingLineIndices(
            in: textDiff,
            query: activeFindQuery,
            caseSensitive: activeFindCaseSensitive
        )
    }

    private var activeMatchIndex: Int? {
        let matches = matchIndices
        guard !matches.isEmpty else { return nil }
        return matches[currentMatchCursor % matches.count]
    }

    private var localPatchContext: (change: LocalChange, isStaged: Bool)? {
        guard case .local(let change, let isStaged) = target,
              !change.isConflicted,
              !(change.workTree == .untracked && !isStaged) else {
            return nil
        }
        return (change, isStaged)
    }

    private var loadKey: String {
        let targetKey: String
        switch target {
        case .local(let change, let isStaged):
            targetKey = "local|\(isStaged)|\(change.path)|\(change.index.rawValue)|\(change.workTree.rawValue)"
        case .commit(let commit, let file):
            targetKey = "commit|\(commit.sha)|\(file.path)"
        case .revisions(let base, let target, let file):
            targetKey = "revisions|\(base)|\(target)|\(file.path)"
        case nil:
            targetKey = "none"
        }
        return "\(repoURL?.path ?? "")|\(targetKey)|\(showWhitespaceChanges)|\(allowLarge)|\(reloadNonce)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let target {
                header(for: target)
                if isFinding && result?.textDiff != nil {
                    findBar
                }
                if let patchError {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticColor.error)
                        Text(patchError)
                            .font(.caption)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") { self.patchError = nil }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    .background(Surface.errorFill)
                }
                Divider()
                content(for: target)
            } else {
                ContentUnavailableView("Select a file to view its changes", systemImage: "doc.text")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: target) { _, _ in
            allowLarge = false
            selectedLineIndices = []
            lastClickedIndex = nil
            patchError = nil
            currentMatchCursor = 0
        }
        .onChange(of: activeFindQuery) { _, _ in
            currentMatchCursor = 0
        }
        .onChange(of: activeFindCaseSensitive) { _, _ in
            currentMatchCursor = 0
        }
        .onChange(of: sideBySide) { _, _ in
            currentMatchCursor = 0
        }
        .onChange(of: findModel?.focusDiffFindToken ?? 0) { _, _ in
            if isFinding {
                findFieldFocused = true
            }
        }
        .onChange(of: findModel?.diffFindNextToken ?? 0) { _, _ in
            stepMatch(delta: 1)
        }
        .onChange(of: findModel?.diffFindPreviousToken ?? 0) { _, _ in
            stepMatch(delta: -1)
        }
        .task(id: loadKey) {
            await loadDiff()
        }
    }

    private func openFind() {
        if let findModel {
            findModel.requestFindInDiff()
        } else {
            localIsFinding = true
        }
        findFieldFocused = true
    }

    private func closeFind() {
        if let findModel {
            findModel.closeFindInDiff()
        } else {
            localIsFinding = false
            localFindQuery = ""
        }
        currentMatchCursor = 0
        findFieldFocused = false
    }

    private func stepMatch(delta: Int) {
        let count = matchIndices.count
        guard count > 0 else { return }
        currentMatchCursor = (currentMatchCursor + delta + count) % count
    }

    private var findBar: some View {
        let matches = matchIndices
        let displayIndex = matches.isEmpty ? 0 : (currentMatchCursor % matches.count) + 1
        return HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Find in diff…", text: findQueryBinding)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($findFieldFocused)
                    .accessibilityLabel("Find in diff")
                    .onSubmit {
                        let reverse = NSEvent.modifierFlags.contains(.shift)
                        stepMatch(delta: reverse ? -1 : 1)
                    }
                    .onExitCommand { closeFind() }
                if !activeFindQuery.isEmpty {
                    Text("\(displayIndex) of \(matches.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(matches.isEmpty ? SemanticColor.error : .secondary)
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).stroke(Surface.hairline, lineWidth: 1))

            Toggle(isOn: findCaseSensitiveBinding) {
                Text("Aa")
                    .font(.caption.weight(.semibold))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Match case")
            .accessibilityLabel("Case Sensitive")

            Button {
                stepMatch(delta: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(matches.isEmpty)
            .help("Find previous match (⌘⇧G)")
            .accessibilityLabel("Find Previous")

            Button {
                stepMatch(delta: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(matches.isEmpty)
            .help("Find next match (⌘G)")
            .accessibilityLabel("Find Next")

            Button {
                closeFind()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Close Find in Diff (Esc)")
            .accessibilityLabel("Close Find in Diff")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func header(for target: DiffTarget) -> some View {
        HStack(spacing: Space.sm) {
            Text(target.title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(target.title)
                .gridProbe("diffTitle", area: "diffHeader", edge: nil)

            if let textDiff = result?.textDiff {
                HStack(spacing: Space.xs) {
                    Text("+\(textDiff.addedLines)")
                        .foregroundStyle(SemanticColor.added)
                    Text("-\(textDiff.deletedLines)")
                        .foregroundStyle(SemanticColor.deleted)
                }
                .font(.caption.monospacedDigit())
            }

            Spacer()

            if let ctx = localPatchContext, !sideBySide, !selectedLineIndices.isEmpty {
                let count = selectedLineIndices.count
                let noun = count == 1 ? "Line" : "Lines"
                HStack(spacing: Space.xs) {
                    if ctx.isStaged {
                        Button("Unstage \(count) \(noun)") {
                            applyPatch(indices: selectedLineIndices, mode: .unstage)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)
                    } else {
                        Button("Stage \(count) \(noun)") {
                            applyPatch(indices: selectedLineIndices, mode: .stage)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)

                        Button("Discard \(count) \(noun)", role: .destructive) {
                            applyPatch(indices: selectedLineIndices, mode: .discard)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)
                    }

                    Button("Clear") {
                        selectedLineIndices = []
                        lastClickedIndex = nil
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
            }

            GlassEffectContainer(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    if result?.textDiff != nil {
                        if isFinding {
                            Button {
                                closeFind()
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.small)
                            .help("Close Find in Diff (Esc)")
                            .accessibilityLabel("Find in Diff")
                            .accessibilityAddTraits(.isSelected)
                        } else {
                            Button {
                                openFind()
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .help("Find in diff (⌘⌥⇧F)")
                            .accessibilityLabel("Find in Diff")
                        }
                    }

                    if showWhitespaceChanges {
                        Button {
                            showWhitespaceChanges.toggle()
                        } label: {
                            Image(systemName: "paragraphsign")
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .help("Show whitespace changes")
                        .accessibilityLabel("Show whitespace changes")
                        .accessibilityAddTraits(.isSelected)
                    } else {
                        Button {
                            showWhitespaceChanges.toggle()
                        } label: {
                            Image(systemName: "paragraphsign")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help("Show whitespace changes")
                        .accessibilityLabel("Show whitespace changes")
                    }

                    if sideBySide {
                        Button {
                            sideBySide.toggle()
                        } label: {
                            Image(systemName: "rectangle.split.2x1")
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .help("Show changes side by side")
                        .accessibilityLabel("Show changes side by side")
                        .accessibilityAddTraits(.isSelected)
                    } else {
                        Button {
                            sideBySide.toggle()
                        } label: {
                            Image(systemName: "rectangle.split.2x1")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help("Show changes side by side")
                        .accessibilityLabel("Show changes side by side")
                    }
                }
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(.bar)
        .gridArea("diffHeader", inset: Space.md)
    }

    @ViewBuilder
    private func content(for target: DiffTarget) -> some View {
        if showLoading && result == nil {
            ProgressView("Loading Diff…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result {
            if result.isBinary, ImageDiff.isImage(target.path), let repoURL {
                ImageDiffView(target: target, repoURL: repoURL)
            } else if result.isBinary {
                let desc = binaryDescription(result.binaryInfo)
                ContentUnavailableView(desc, systemImage: "doc.zipper")
            } else if result.isTooLarge {
                ContentUnavailableView {
                    Label("Diff is too large to show", systemImage: "doc.badge.ellipsis")
                } actions: {
                    Button("Show Anyway") {
                        allowLarge = true
                    }
                }
            } else if result.isSubmoduleChange {
                ContentUnavailableView("Submodule Changed", systemImage: "shippingbox")
            } else if let textDiff = result.textDiff {
                let matches = Set(matchIndices)
                if sideBySide {
                    SideBySideDiffBody(
                        diff: textDiff,
                        rows: sideBySideRows,
                        highlightedLines: highlightedLines,
                        matchingRowIndices: matches,
                        activeMatchRowIndex: activeMatchIndex
                    )
                } else {
                    UnifiedDiffBody(
                        diff: textDiff,
                        highlightedLines: highlightedLines,
                        matchingLineIndices: matches,
                        activeMatchLineIndex: activeMatchIndex,
                        patchContext: localPatchContext,
                        selectedLineIndices: $selectedLineIndices,
                        lastClickedIndex: $lastClickedIndex,
                        isApplying: isApplyingPatch,
                        onApplyHunk: { indices, mode in
                            applyPatch(indices: indices, mode: mode)
                        }
                    )
                }
            } else {
                ContentUnavailableView("No text changes", systemImage: "doc.text")
            }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadDiff() async {
        guard let target, let repoURL else {
            result = nil
            showLoading = false
            return
        }

        result = nil
        showLoading = false

        let loadingTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled {
                showLoading = true
            }
        }

        let loaded = await TextDiffCommand.load(
            for: target,
            in: repoURL,
            ignoreWhitespace: !showWhitespaceChanges,
            allowLarge: allowLarge
        )

        loadingTask.cancel()
        guard !Task.isCancelled else { return }
        let computedRows: [SideBySideRow]
        let computedHighlights: [Int: AttributedString]
        if let textDiff = loaded.textDiff {
            let filePath = target.path
            (computedRows, computedHighlights) = await Task.detached(priority: .userInitiated) {
                let rows = textDiff.sideBySideRows()
                let spans = WordDiff.computeSpans(for: textDiff)
                let highlights = SyntaxHighlighter.highlightDiff(textDiff, path: filePath, inlineSpans: spans)
                return (rows, highlights)
            }.value
        } else {
            computedRows = []
            computedHighlights = [:]
        }
        guard !Task.isCancelled else { return }
        showLoading = false
        result = loaded
        sideBySideRows = computedRows
        highlightedLines = computedHighlights
        selectedLineIndices = []
        lastClickedIndex = nil
    }

    private func applyPatch(indices: Set<Int>, mode: PatchApplyMode) {
        guard let repoURL,
              let ctx = localPatchContext,
              let diff = result?.textDiff,
              !indices.isEmpty,
              !isApplyingPatch else {
            return
        }
        guard let patch = PatchGenerator.generate(
            path: ctx.change.path,
            diff: diff,
            selectedLineIndices: indices,
            revert: mode.isReverse
        ) else {
            return
        }

        isApplyingPatch = true
        patchError = nil
        Task {
            do {
                try await ApplyCommand.apply(patch: patch, mode: mode, in: repoURL)
                selectedLineIndices = []
                lastClickedIndex = nil
                isApplyingPatch = false
                reloadNonce += 1
                onWorkingCopyChanged?()
            } catch {
                isApplyingPatch = false
                patchError = "\(error)"
            }
        }
    }

    private func binaryDescription(_ info: BinaryDiffInfo?) -> String {
        guard let info else { return "Binary file" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let oldStr = formatter.string(fromByteCount: info.oldSize)
        let newStr = formatter.string(fromByteCount: info.newSize)
        return "Binary file, \(oldStr) → \(newStr)"
    }
}

private struct UnifiedDiffBody: View {
    let diff: TextDiff
    let highlightedLines: [Int: AttributedString]
    let matchingLineIndices: Set<Int>
    let activeMatchLineIndex: Int?
    let patchContext: (change: LocalChange, isStaged: Bool)?
    @Binding var selectedLineIndices: Set<Int>
    @Binding var lastClickedIndex: Int?
    let isApplying: Bool
    let onApplyHunk: (Set<Int>, PatchApplyMode) -> Void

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
                        ForEach(Array(diff.lines.enumerated()), id: \.element.id) { index, line in
                            let hunk = line.type == .indicator ? hunkMap[index] : nil
                            let isSelectable = patchContext != nil && (line.type == .added || line.type == .deleted)
                            UnifiedDiffLineRow(
                                line: line,
                                highlightedContent: highlightedLines[line.id],
                                lineNumberWidth: lineNumberWidth,
                                isSelected: selectedLineIndices.contains(index),
                                isSearchMatch: matchingLineIndices.contains(index),
                                isActiveSearchMatch: activeMatchLineIndex == index,
                                isSelectable: isSelectable,
                                showSelectionGutter: patchContext != nil,
                                hunk: hunk,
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
                            .id(index)
                        }
                    }
                    .frame(minWidth: max(geo.size.width, Layout.diffMinWidth),
                           minHeight: geo.size.height,
                           alignment: .topLeading)
                }
                .defaultScrollAnchor(.topLeading)
                .onChange(of: activeMatchLineIndex) { _, target in
                    if let target {
                        proxy.scrollTo(target, anchor: .center)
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

private struct UnifiedDiffLineRow: View {
    let line: TextDiffLine
    let highlightedContent: AttributedString?
    let lineNumberWidth: CGFloat
    let isSelected: Bool
    let isSearchMatch: Bool
    let isActiveSearchMatch: Bool
    let isSelectable: Bool
    let showSelectionGutter: Bool
    let hunk: DiffHunk?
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
                    .font(.caption2)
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
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                        .disabled(isApplying)
                    } else {
                        Button("Stage Hunk") {
                            onApplyHunk(.stage)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                        .disabled(isApplying)

                        Button("Discard Hunk", role: .destructive) {
                            onApplyHunk(.discard)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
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

private struct SideBySideDiffBody: View {
    let diff: TextDiff
    let rows: [SideBySideRow]
    let highlightedLines: [Int: AttributedString]
    let matchingRowIndices: Set<Int>
    let activeMatchRowIndex: Int?

    private var lineNumberWidth: CGFloat {
        let digits = max(3, String(diff.maxLineNumber).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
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
                            .id(index)
                        } else {
                            HStack(spacing: 0) {
                                sideCell(line: row.old, isNewSide: false, isMatch: isMatch, isActiveMatch: isActive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Divider()
                                sideCell(line: row.new, isNewSide: true, isMatch: isMatch, isActiveMatch: isActive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(index)
                        }
                    }
                }
            }
            .onChange(of: activeMatchRowIndex) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
        .textSelection(.enabled)
        .background(Surface.editor)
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
                    .font(.caption2)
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
