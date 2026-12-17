import Foundation

/// How many unchanged lines a diff shows around a change, mirrors `IncrUnified`, `DecrUnified` and
/// `_entireFileLines` in src/ViewModels/DiffContext.cs.
public enum DiffContext {
    public static let minimum = 4
    public static let allLines = 999_999_999

    public static func stepped(_ lines: Int, by delta: Int) -> Int {
        max(minimum, lines + delta)
    }
}

extension TextDiff {
    /// Git joins hunks when more lines are shown, up to one hunk for the whole file. This cuts them where
    /// they end with the fewest lines shown, so staging a hunk does the same at every context size.
    public func separatingHunks(contextLines: Int) -> TextDiff {
        let context = DiffContext.minimum
        var out: [TextDiffLine] = []
        out.reserveCapacity(lines.count)
        var header: Int?
        var hasChange = false
        var unchanged = 0
        var cut = false

        /// Rewrites the numbers of the hunk at `header` from the lines below it, keeping git's heading.
        func closeHunk() {
            guard cut, let header else { return }
            let body = out[(header + 1)...]
            let old = body.filter { $0.type != .added }, new = body.filter { $0.type != .deleted }
            let heading = out[header].content.components(separatedBy: " @@").dropFirst().joined(separator: " @@")
            out[header] = TextDiffLine(
                type: .indicator,
                content: "@@ -\(old.first?.oldLineNumber ?? 0),\(old.count) +\(new.first?.newLineNumber ?? 0),\(new.count) @@\(heading)"
            )
        }

        for line in lines {
            switch line.type {
            case .indicator:
                closeHunk()
                (header, hasChange, unchanged, cut) = (out.count, false, 0, false)
            case .added, .deleted:
                // Above the first change of a whole file there is nothing left out to mark.
                let movesHeader = !hasChange && contextLines >= DiffContext.allLines && unchanged > context
                if movesHeader, let old = header {
                    out.remove(at: old)
                    header = nil
                }
                if movesHeader || (hasChange && unchanged > 2 * context) {
                    let start = out.count - context
                    let tail = out[start...]
                    out.removeSubrange(start...)
                    cut = true
                    closeHunk()
                    header = out.count
                    out.append(TextDiffLine(type: .indicator, content: "@@ @@"))
                    out += tail
                    cut = true
                }
                hasChange = true
                unchanged = 0
            case .normal, .none:
                unchanged += 1
            }
            out.append(line)
        }
        closeHunk()

        var result = self
        result.lines = out
        for i in result.lines.indices { result.lines[i].id = i }
        return result
    }
}

/// A row of a diff on screen, the same line whatever the number of lines around it.
public struct DiffRowKey: Hashable, Sendable {
    public let old: Int
    public let new: Int
    public let isChange: Bool
    public var isLine: Bool { old > 0 || new > 0 }

    public init(_ line: TextDiffLine) {
        self.init(old: line, new: line)
    }

    public init(_ row: SideBySideRow) {
        self.init(old: row.old, new: row.new)
    }

    private init(old: TextDiffLine?, new: TextDiffLine?) {
        self.old = old?.oldLineNumber ?? 0
        self.new = new?.newLineNumber ?? 0
        isChange = [old, new].contains { $0?.type == .added || $0?.type == .deleted }
    }
}

/// Where to scroll when more or fewer lines are shown.
public enum DiffPlace {
    /// The row to put at the top so the first change on screen stays where it is. Without one on screen,
    /// the first line does, and when that line goes away, the nearest change comes to the top.
    public static func topRow(from before: [DiffRowKey], visible: ClosedRange<Int>?, to after: [DiffRowKey]) -> Int? {
        guard let visible, visible.lowerBound < before.count else { return nil }
        let shown = visible.clamped(to: 0...(before.count - 1))
        let anchor = shown.first { before[$0].isChange } ?? shown.first { before[$0].isLine }
        if let anchor, let row = after.firstIndex(of: before[anchor]) {
            return max(0, row - (anchor - shown.lowerBound))
        }
        let nearest = before.indices.filter { before[$0].isChange }
            .min { abs($0 - shown.lowerBound) < abs($1 - shown.lowerBound) }
        guard let nearest, let row = after.firstIndex(of: before[nearest]) else { return nil }
        return max(0, row - DiffContext.minimum)
    }
}
