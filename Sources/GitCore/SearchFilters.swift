import Foundation

/// Pure filtering and search helpers shared across Local Changes, Commit Detail, Compare, Diff, and Sidebar.
public enum SearchFilters {
    /// Filters local changes by path or original path (case-insensitive substring match).
    public static func filterLocalChanges(_ changes: [LocalChange], query: String) -> [LocalChange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return changes }
        return changes.filter { change in
            change.path.localizedCaseInsensitiveContains(trimmed)
                || (!change.originalPath.isEmpty && change.originalPath.localizedCaseInsensitiveContains(trimmed))
        }
    }

    /// Filters commit/comparison file changes by path (case-insensitive substring match).
    public static func filterFileChanges(_ files: [FileChange], query: String) -> [FileChange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return files }
        return files.filter { file in
            file.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Filters submodules by path, URL, or branch.
    public static func filterSubmodules(_ submodules: [Submodule], query: String) -> [Submodule] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return submodules }
        return submodules.filter { sub in
            sub.path.localizedCaseInsensitiveContains(trimmed)
                || sub.url.localizedCaseInsensitiveContains(trimmed)
                || sub.branch.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Filters worktrees by name, branch, or full path.
    public static func filterWorktrees(_ worktrees: [Worktree], query: String) -> [Worktree] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return worktrees }
        return worktrees.filter { wt in
            wt.name.localizedCaseInsensitiveContains(trimmed)
                || wt.path.localizedCaseInsensitiveContains(trimmed)
                || wt.branchName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Records a search query at the front of a deduplicated recent-queries list.
    public static func recordRecentQuery(_ query: String, into existing: [String], limit: Int = 10) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return existing }
        var next = existing.filter { $0 != trimmed }
        next.insert(trimmed, at: 0)
        if next.count > limit {
            next = Array(next.prefix(limit))
        }
        return next
    }
}

/// One line-level match inside a `TextDiff`.
public struct DiffSearchMatch: Equatable, Hashable, Sendable {
    public let lineIndex: Int
    public let ranges: [Range<String.Index>]

    public init(lineIndex: Int, ranges: [Range<String.Index>]) {
        self.lineIndex = lineIndex
        self.ranges = ranges
    }
}

/// Pure matcher for Find in Diff.
public enum DiffSearch {
    /// Returns all line indices whose content matches `query`.
    public static func matchingLineIndices(
        in diff: TextDiff,
        query: String,
        caseSensitive: Bool = false
    ) -> [Int] {
        guard !query.isEmpty else { return [] }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var hits: [Int] = []
        for (index, line) in diff.lines.enumerated() {
            if line.content.range(of: query, options: options) != nil {
                hits.append(index)
            }
        }
        return hits
    }

    /// Returns all matching ranges within a single string.
    public static func matchRanges(
        in text: String,
        query: String,
        caseSensitive: Bool = false
    ) -> [Range<String.Index>] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: query, options: options, range: searchStart..<text.endIndex) {
            ranges.append(range)
            searchStart = range.upperBound
        }
        return ranges
    }

    /// Returns the side-by-side row indices that match `query` on either side.
    public static func matchingSideBySideRowIndices(
        in rows: [SideBySideRow],
        query: String,
        caseSensitive: Bool = false
    ) -> [Int] {
        guard !query.isEmpty else { return [] }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var hits: [Int] = []
        for (index, row) in rows.enumerated() {
            let leftMatches = row.old?.content.range(of: query, options: options) != nil
            let rightMatches = row.new?.content.range(of: query, options: options) != nil
            if leftMatches || rightMatches {
                hits.append(index)
            }
        }
        return hits
    }
}
