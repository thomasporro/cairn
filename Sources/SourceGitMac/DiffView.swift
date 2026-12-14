import GitCore
import SwiftUI

struct DiffView: View {
    let target: DiffTarget?
    let repoURL: URL?
    @Binding var sideBySide: Bool

    @State private var result: DiffResult?
    @State private var showLoading = false
    @State private var showWhitespaceChanges = true
    @State private var allowLarge = false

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
        return "\(repoURL?.path ?? "")|\(targetKey)|\(showWhitespaceChanges)|\(allowLarge)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let target {
                header(for: target)
                Divider()
                content(for: target)
            } else {
                ContentUnavailableView("Select a file to view its changes", systemImage: "doc.text")
            }
        }
        .onChange(of: target) { _, _ in
            allowLarge = false
        }
        .task(id: loadKey) {
            await loadDiff()
        }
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

            Toggle(isOn: $showWhitespaceChanges) {
                Image(systemName: "paragraphsign")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Show whitespace changes")
            .accessibilityLabel("Show whitespace changes")

            Toggle(isOn: $sideBySide) {
                Image(systemName: "rectangle.split.2x1")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Show changes side by side")
            .accessibilityLabel("Show changes side by side")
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
            if result.isBinary {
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
                if sideBySide {
                    SideBySideDiffBody(diff: textDiff)
                } else {
                    UnifiedDiffBody(diff: textDiff)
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
        showLoading = false
        result = loaded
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

    private var lineNumberWidth: CGFloat {
        let digits = max(3, String(diff.maxLineNumber).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diff.lines) { line in
                        UnifiedDiffLineRow(line: line, lineNumberWidth: lineNumberWidth)
                    }
                }
                .frame(minWidth: max(geo.size.width, Layout.diffMinWidth),
                       minHeight: geo.size.height,
                       alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
        }
        .textSelection(.enabled)
        .background(Surface.editor)
    }
}

private struct UnifiedDiffLineRow: View {
    let line: TextDiffLine
    let lineNumberWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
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

            Text(line.content.isEmpty ? " " : line.content)
                .foregroundStyle(line.type == .indicator ? .secondary : .primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if line.noNewLineEndOfFile {
                Text("⏎ No newline at end of file")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, Space.sm)
            }

            Spacer(minLength: Space.lg)
        }
        .font(.system(.body, design: .monospaced))
        .padding(.vertical, 1)
        .background(backgroundColor)
    }

    private var gutterColor: Color {
        switch line.type {
        case .added: SemanticColor.added
        case .deleted: SemanticColor.deleted
        default: .secondary
        }
    }

    private var backgroundColor: Color {
        switch line.type {
        case .added: Surface.diffAddedFill
        case .deleted: Surface.diffDeletedFill
        case .indicator: Surface.diffIndicatorFill
        default: .clear
        }
    }
}

private struct SideBySideDiffBody: View {
    let diff: TextDiff

    private var rows: [SideBySideRow] {
        diff.sideBySideRows()
    }

    private var lineNumberWidth: CGFloat {
        let digits = max(3, String(diff.maxLineNumber).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.old?.type == .indicator {
                        HStack {
                            Text(row.old?.content ?? "")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, 2)
                            Spacer()
                        }
                        .background(Surface.diffIndicatorFill)
                    } else {
                        HStack(spacing: 0) {
                            sideCell(line: row.old, isNewSide: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                            sideCell(line: row.new, isNewSide: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .textSelection(.enabled)
        .background(Surface.editor)
    }

    private func sideCell(line: TextDiffLine?, isNewSide: Bool) -> some View {
        HStack(spacing: 0) {
            let numText = line.map { isNewSide ? $0.newLineText : $0.oldLineText } ?? ""
            Text(numText)
                .frame(width: lineNumberWidth, alignment: .trailing)
                .padding(.trailing, Space.sm)
                .foregroundStyle(.secondary)

            Text(line?.gutterSymbol ?? "")
                .frame(width: Layout.diffGutterWidth, alignment: .center)
                .foregroundStyle(gutterColor(for: line?.type))

            Text((line?.content).flatMap { $0.isEmpty ? " " : $0 } ?? " ")
                .lineLimit(1)
                .truncationMode(.tail)

            if line?.noNewLineEndOfFile == true {
                Text("⏎")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, Space.xs)
                    .help("No newline at end of file")
            }

            Spacer(minLength: Space.xs)
        }
        .font(.system(.body, design: .monospaced))
        .padding(.vertical, 1)
        .background(cellBackground(for: line?.type))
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
