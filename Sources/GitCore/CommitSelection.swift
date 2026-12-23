import Foundation

/// Which commits are selected in History. `lead` is the one the detail pane, the graph and the arrow keys follow.
public struct CommitSelection: Equatable, Sendable {
    public private(set) var lead: String?
    /// Empty unless several commits are selected; then it includes `lead`.
    public private(set) var several: Set<String> = []
    /// Where a Shift-click range starts.
    private var anchor: String?

    public init(_ lead: String? = nil) {
        self.lead = lead
        anchor = lead
    }

    public func contains(_ id: String) -> Bool {
        several.isEmpty ? lead == id : several.contains(id)
    }

    /// Command-click. The last selected commit stays selected.
    public mutating func toggle(_ id: String, in rows: [String]) {
        var ids = several.isEmpty ? Set(lead.map { [$0] } ?? []) : several
        if ids.remove(id) == nil {
            ids.insert(id)
            lead = id
        } else if ids.isEmpty {
            return
        } else if lead == id {
            lead = Self.nearest(to: id, of: ids, in: rows)
        }
        anchor = ids.contains(id) ? id : lead
        several = ids.count > 1 ? ids : []
    }

    /// Shift-click and Shift-arrow: everything from the anchor to `id`.
    public mutating func extend(to id: String, in rows: [String]) {
        guard let anchor, let from = rows.firstIndex(of: anchor), let to = rows.firstIndex(of: id) else {
            self = CommitSelection(id)
            return
        }
        let ids = Set(rows[min(from, to)...max(from, to)])
        lead = id
        several = ids.count > 1 ? ids : []
    }

    /// After a reload: drops the commits `rows` no longer has.
    public mutating func keep(only rows: [String: Int]) {
        guard !several.isEmpty else {
            if let lead, rows[lead] == nil { self = CommitSelection() }
            return
        }
        let left = several.filter { rows[$0] != nil }
        if let lead, !left.contains(lead) {
            self.lead = left.min { rows[$0, default: 0] < rows[$1, default: 0] }
        }
        if let anchor, !left.contains(anchor) { self.anchor = lead }
        several = left.count > 1 ? left : []
    }

    private static func nearest(to id: String, of ids: Set<String>, in rows: [String]) -> String? {
        let selected = rows.indices.filter { ids.contains(rows[$0]) }
        guard let from = rows.firstIndex(of: id) else { return selected.first.map { rows[$0] } }
        return selected.min { abs($0 - from) < abs($1 - from) }.map { rows[$0] }
    }
}

/// What History can do with several selected commits, mirroring `CreateContextMenuForMultipleCommits`
/// in `Views/Histories.axaml.cs`. `commits` are in History order, newest first.
public struct CommitBatch: Equatable, Sendable {
    public let commits: [Commit]

    public init(_ commits: [Commit]) {
        self.commits = commits
    }

    public var oldestFirst: [Commit] { commits.reversed() }
    public var canCherryPick: Bool { !commits.contains(where: \.isMerge) }
    public var canMerge: Bool { !commits.contains(where: \.isMerged) }

    public var shas: String { commits.map(\.sha).joined(separator: "\n") }
    public var subjects: String { commits.map(\.subject).joined(separator: "\n") }
    public var shasAndSubjects: String { commits.map(\.shaAndSubject).joined(separator: "\n") }

    /// The commit to rebase onto to squash these into one, or nil when that is not possible.
    /// A merge above them rules it out too: the rebase would flatten it.
    public func squashBase(in history: [Commit], index: [String: Int], head: String?) -> Commit? {
        guard commits.count > 1, let oldest = commits.last, let last = index[oldest.sha] else { return nil }
        var pending = commits[...]
        var next = head
        while let sha = next, let i = index[sha], i <= last, history[i].parents.count == 1 {
            if sha == pending.first?.sha {
                pending.removeFirst()
            } else if pending.count < commits.count {
                return nil
            }
            next = history[i].parents[0]
            if pending.isEmpty { return next.flatMap { index[$0] }.map { history[$0] } }
        }
        return nil
    }

    /// Oldest first, so `git am *.patch` applies them in order. Cleans the subject like `SaveCommitAsPatchAsync`.
    public var patches: [(commit: Commit, fileName: String)] {
        oldestFirst.enumerated().map { i, commit in
            let subject = commit.subject
                .filter { !"/\\:,*?\"<>|`$^%[]+-".contains($0) }
                .prefix(48)
                .map { $0 == " " || $0 == "\t" ? "-" : String($0) }
                .joined()
            return (commit, String(format: "%04d-", i + 1) + subject + ".patch")
        }
    }

    public func savePatches(to folder: URL, in repo: URL) async throws {
        for (commit, name) in patches {
            try await PatchArchiveCommand.formatPatch(
                commit: commit.sha, saveTo: folder.appendingPathComponent(name), in: repo
            )
        }
    }

    public func messages(in repo: URL) async throws -> String {
        let out = try await Git.run(
            ["show", "--no-show-signature", "-s", "--format=%B%x00"] + commits.map(\.sha), in: repo
        )
        return out.split(separator: "\0")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n-----\n")
    }

    /// The message for cherry-picking without committing: git only leaves the last one.
    public var combinedCherryPickMessage: String {
        oldestFirst.map(\.subject).joined(separator: "\n") + "\n\n"
            + oldestFirst.map { "(cherry picked from commit \($0.sha))" }.joined(separator: "\n")
    }
}

extension Commit {
    public var shaAndSubject: String { "\(shortSHA) - \(subject)" }
}
