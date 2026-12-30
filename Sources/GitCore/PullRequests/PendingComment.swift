import Foundation

/// A line by its number in the file on one side, so it stays the same in every view and with any number of lines around changes.
public struct DiffAnchor: Hashable, Sendable {
    public let side: PullRequestThread.Side
    public let line: Int

    public init(_ side: PullRequestThread.Side, _ line: Int) {
        self.side = side
        self.line = line
    }
}

/// Some lines on one side of a diff.
public struct DiffLineRange: Hashable, Sendable {
    public let side: PullRequestThread.Side
    public let start: Int
    public let end: Int
    public let code: String
    /// Of the `TextDiffLine`s.
    public let ids: Set<Int>

    public init(side: PullRequestThread.Side, start: Int, end: Int, code: String, ids: Set<Int>) {
        (self.side, self.start, self.end, self.code, self.ids) = (side, start, end, code, ids)
    }
}

extension TextDiffLine {
    fileprivate func number(on side: PullRequestThread.Side) -> Int? {
        switch type {
        case .deleted: side == .left ? oldLineNumber : nil
        case .added: side == .right ? newLineNumber : nil
        case .normal: side == .left ? oldLineNumber : newLineNumber
        case .indicator, .none: nil
        }
    }
}

extension TextDiff {
    /// The id of the line at each place. An unchanged line has a place on both sides.
    public var anchors: [DiffAnchor: Int] {
        var anchors: [DiffAnchor: Int] = [:]
        for line in lines {
            for side in [PullRequestThread.Side.left, .right] {
                if let number = line.number(on: side) { anchors[DiffAnchor(side, number)] = line.id }
            }
        }
        return anchors
    }

    /// The ids of the lines GitHub takes a comment on: what its own diff shows, three lines around each change.
    public var commentable: Set<Int> {
        var near = Set<Int>()
        for (index, line) in lines.enumerated() where line.type == .added || line.type == .deleted {
            near.insert(line.id)
            for step in [-1, 1] {
                var other = index + step, left = 3
                while left > 0, lines.indices.contains(other), lines[other].type == .normal {
                    near.insert(lines[other].id)
                    (other, left) = (other + step, left - 1)
                }
            }
        }
        return near
    }

    /// The lines between two of them, as far from the first as one comment can reach. The side is that of the last line.
    public func lineRange(from first: Int, to last: Int) -> DiffLineRange? {
        let allowed = commentable
        guard let from = lines.firstIndex(where: { $0.id == first }), let to = lines.firstIndex(where: { $0.id == last }), allowed.contains(first) else { return nil }
        var other = from
        let step = to < from ? -1 : 1
        while other != to, allowed.contains(lines[other + step].id) { other += step }
        let part = lines[min(from, other)...max(from, other)]
        let side: PullRequestThread.Side = part.last?.type == .deleted ? .left : .right
        let chosen = part.filter { $0.number(on: side) != nil }
        guard let start = chosen.first?.number(on: side), let end = chosen.last?.number(on: side) else { return nil }
        return DiffLineRange(side: side, start: start, end: end, code: chosen.map(\.content).joined(separator: "\n"), ids: Set(chosen.map(\.id)))
    }

    /// The same by line numbers. nil when a line is not there or takes no comment.
    public func lineRange(_ side: PullRequestThread.Side, _ start: Int, _ end: Int) -> DiffLineRange? {
        let anchors = anchors
        guard let first = anchors[DiffAnchor(side, start)], let last = anchors[DiffAnchor(side, end)],
              let from = lines.firstIndex(where: { $0.id == first }), let to = lines.firstIndex(where: { $0.id == last }), from <= to,
              commentable.isSuperset(of: lines[from...to].map(\.id)) else { return nil }
        let chosen = lines[from...to].filter { $0.number(on: side) != nil }
        return DiffLineRange(side: side, start: start, end: end, code: chosen.map(\.content).joined(separator: "\n"), ids: Set(chosen.map(\.id)))
    }

    /// The threads by the id of their line, and the ones whose line is not in this diff. The text of the line has to be the same
    /// too: the diff can be of another commit than the one the host has.
    public func place(_ threads: [PullRequestThread]) -> (lines: [Int: [PullRequestThread]], rest: [PullRequestThread]) {
        let anchors = anchors, content = Dictionary(lines.map { ($0.id, $0.content) }) { first, _ in first }
        var placed: [Int: [PullRequestThread]] = [:], rest: [PullRequestThread] = []
        for thread in threads {
            if !thread.isOutdated, let line = thread.line, let id = anchors[DiffAnchor(thread.side, line)],
               thread.diffLines(1).first.map({ $0.content == content[id] }) ?? true {
                placed[id, default: []].append(thread)
            } else {
                rest.append(thread)
            }
        }
        return (placed, rest)
    }
}

/// The user's own comment on lines of a pull request, sent with the review. Kept in Cairn until then.
public struct PendingComment: Codable, Identifiable, Hashable, Sendable {
    public private(set) var id = UUID()
    public var path: String
    public var side: PullRequestThread.Side
    public var startLine: Int
    public var line: Int
    /// The lines it is about.
    public var code: String
    /// The commit with these lines: the start of the diff for the left side, the end for the right one.
    public var commit: String
    public var body = ""

    public init(path: String, range: DiffLineRange, commit: String) {
        (self.path, self.commit) = (path, commit)
        (side, startLine, line, code) = (range.side, range.start, range.end, range.code)
    }

    /// "line 12", "lines 12–14"
    public var lines: String { startLine == line ? "line \(line)" : "lines \(startLine)–\(line)" }

    /// Moves it to other lines and keeps the text.
    public mutating func move(to other: PendingComment) {
        (path, side, startLine, line, code, commit) = (other.path, other.side, other.startLine, other.line, other.code, other.commit)
    }

    /// A block the author can accept as it is, with the lines to change.
    public var suggestion: String { Self.fenced(code, "suggestion") }

    var lineComment: PullRequestReview.LineComment {
        .init(path: path, body: body, side: side, line: line, startLine: startLine == line ? nil : startLine)
    }

    private static func fenced(_ code: String, _ language: String) -> String {
        var fence = "```"
        while code.contains(fence) { fence += "`" }
        return "\(fence)\(language)\n\(code)\n\(fence)"
    }

    /// `comments` where they are in the diff from `base` to `head`. One whose lines changed is left out.
    public static func place(_ comments: [PendingComment], from base: String, to head: String, in repo: URL) async throws -> [PendingComment] {
        guard !comments.isEmpty else { return [] }
        let files = try await CompareRevisions.load(start: base, end: head, in: repo)
        var diffs: [String: TextDiff] = [:], placed: [PendingComment] = []
        for comment in comments {
            guard let file = files.first(where: { $0.path == comment.path }) else { continue }
            if diffs[file.path] == nil {
                diffs[file.path] = await TextDiffCommand.load(for: .revisions(base: base, target: head, file: file), in: repo, allowLarge: true).textDiff
            }
            let isLeft = comment.side == .left
            if let moved = await comment.moved(
                to: isLeft ? base : head, path: isLeft && !file.originalPath.isEmpty ? file.originalPath : file.path, in: repo
            ), diffs[file.path]?.lineRange(moved.side, moved.startLine, moved.line)?.code == moved.code {
                placed.append(moved)
            }
        }
        try Task.checkCancellation()
        return placed
    }

    /// The same lines in another commit, nil when they changed or git does not have the old one any more.
    private func moved(to other: String, path: String, in repo: URL) async -> PendingComment? {
        guard commit != other else { return self }
        guard let changed = try? await Git.run(["diff", "--name-only", commit, other, "--", path], in: repo) else { return nil }
        var moved = self
        moved.commit = other
        if changed.isEmpty { return moved }
        let file = FileChange(status: "M", path: path)
        let diff = await TextDiffCommand.load(
            for: .revisions(base: commit, target: other, file: file), in: repo, contextLines: DiffContext.allLines, allowLarge: true
        ).textDiff
        let numbers = Dictionary((diff?.lines ?? []).filter { $0.type == .normal }.map { ($0.oldLineNumber, $0.newLineNumber) }) { first, _ in first }
        guard let start = numbers[startLine], let end = numbers[line] else { return nil }
        (moved.startLine, moved.line) = (start, end)
        return moved
    }

    /// The text of a review with the comments that have no line any more, so that none is lost.
    static func text(_ body: String, with outdated: [PendingComment]) -> String {
        ([body] + outdated.map { "`\($0.path)`, \($0.lines):\n\n\(fenced($0.code, ""))\n\n\($0.body)" }).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

extension PullRequestReview {
    /// `placed` is what `PendingComment.place` found of `pending`; the others go into the text.
    public init(verdict: Verdict, body: String, sha: String, pending: [PendingComment], placed: [PendingComment]) {
        let ids = Set(placed.map(\.id))
        self.init(
            verdict: verdict, body: PendingComment.text(body, with: pending.filter { !ids.contains($0.id) }), sha: sha, comments: placed.map(\.lineComment)
        )
    }
}

/// The comments of one pull request that are not sent yet.
struct PendingReview: Codable, Equatable, Sendable {
    let pullRequest: String
    var comments: [PendingComment]
}

extension RepoUIState {
    /// `pullRequest` is a `viewedKey`.
    public func pendingComments(of pullRequest: String) -> [PendingComment] { pendingReviews.first { $0.pullRequest == pullRequest }?.comments ?? [] }

    public mutating func setPendingComments(_ comments: [PendingComment], of pullRequest: String) {
        pendingReviews.removeAll { $0.pullRequest == pullRequest }
        if !comments.isEmpty { pendingReviews.append(PendingReview(pullRequest: pullRequest, comments: comments)) }
    }
}
