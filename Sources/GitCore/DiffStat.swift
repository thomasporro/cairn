import Foundation

/// Total inserted and deleted lines of a commit, from `git diff --numstat`.
public struct DiffStat: Hashable, Sendable {
    public let added: Int
    public let deleted: Int

    public init(added: Int, deleted: Int) {
        self.added = added
        self.deleted = deleted
    }

    /// Share of added lines in 0...1, or nil when no text line changed (renames, binary files).
    public var addedFraction: Double? {
        let total = added + deleted
        return total == 0 ? nil : Double(added) / Double(total)
    }

    /// Compares against the same base as `Diff.args(for:)`, so the totals match the changed-file list.
    public static func args(for commit: Commit) -> [String] {
        Diff.args(for: commit).map { $0 == "--name-status" ? "--numstat" : $0 }
    }

    /// Parses `--numstat -z`: `added<TAB>deleted<TAB>path`, or an empty path followed by the old and
    /// new path for renames. Binary files print `-` for both counts.
    public static func parse(_ output: String) -> DiffStat {
        var added = 0
        var deleted = 0
        var tokens = output.split(separator: "\0").makeIterator()
        while let token = tokens.next() {
            let fields = token.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            added += Int(fields[0]) ?? 0
            deleted += Int(fields[1]) ?? 0
            if fields[2].isEmpty {
                _ = tokens.next()
                _ = tokens.next()
            }
        }
        return DiffStat(added: added, deleted: deleted)
    }
}

/// Picks the hunk that Next Hunk and Previous Hunk jump to.
public enum HunkNavigation {
    /// - Parameters:
    ///   - starts: row index of each hunk's `@@` line, ascending.
    ///   - active: position in `starts` of the last jump.
    ///   - visible: rows on screen. Once the active hunk is scrolled away, stepping restarts from here.
    /// - Returns: the position in `starts` to jump to, staying on the first or last hunk at the ends.
    public static func step(starts: [Int], active: Int?, visible: ClosedRange<Int>?, delta: Int) -> Int? {
        guard !starts.isEmpty else { return nil }
        if let active, starts.indices.contains(active), visible?.contains(starts[active]) ?? true {
            return min(max(active + delta, 0), starts.count - 1)
        }
        let top = visible?.lowerBound ?? 0
        if delta > 0 {
            return starts.firstIndex { $0 > top } ?? starts.count - 1
        }
        return starts.lastIndex { $0 < top } ?? 0
    }
}

/// Old and new size of a file without a text diff: `1.5 MB → 2.9 MB (+1.4 MB)`.
public enum SizeChange {
    /// Pass nil for the side that does not exist.
    public static func text(old: Int64?, new: Int64?) -> String {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        guard let old, let new else { return (new ?? old).map(size) ?? "" }
        if old == new { return "\(size(new)), same size" }
        return "\(size(old)) → \(size(new)) (\(new > old ? "+" : "−")\(size(abs(new - old))))"
    }
}
