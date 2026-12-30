import Foundation
import Testing
@testable import GitCore

@Suite("Comments on lines of a pull request")
struct PendingCommentTests {
    /// 20 lines; line 5 changed, and two lines after line 15 are new.
    private let diff = TextDiffCommand.parse("""
    --- a/a.txt
    +++ b/a.txt
    @@ -1,20 +1,22 @@
     l1
     l2
     l3
     l4
    -l5
    +L5
     l6
     l7
     l8
     l9
     l10
     l11
     l12
     l13
     l14
     l15
    +n1
    +n2
     l16
     l17
     l18
     l19
     l20

    """).textDiff!

    private func id(_ content: String) -> Int { diff.lines.first { $0.content == content }!.id }
    private func thread(_ side: PullRequestThread.Side, _ line: Int?, _ content: String, isOutdated: Bool = false) -> PullRequestThread {
        PullRequestThread(
            id: content, path: "a.txt", side: side, line: line, startLine: nil, originalLine: 1, diffHunk: "@@ -1,1 +1,1 @@\n \(content)",
            isResolved: false, isOutdated: isOutdated, comments: []
        )
    }

    @Test func anchorsAreNumbersInTheFile() {
        let anchors = diff.anchors
        #expect(anchors[.init(.left, 5)] == id("l5") && anchors[.init(.right, 5)] == id("L5"))
        // Unchanged: on both sides, two lines further down on the right.
        #expect(anchors[.init(.left, 16)] == id("l16") && anchors[.init(.right, 18)] == id("l16"))
        #expect(anchors[.init(.right, 16)] == id("n1") && anchors[.init(.left, 21)] == nil)
    }

    @Test func onlyLinesNearAChangeTakeAComment() {
        let all = ["l2", "l3", "l4", "l5", "L5", "l6", "l7", "l8", "l13", "l14", "l15", "n1", "n2", "l16", "l17", "l18"]
        #expect(diff.commentable == Set(all.map(id)))
    }

    @Test func aRangeStaysOnOneSideAndNearTheChange() throws {
        let one = try #require(diff.lineRange(from: id("n1"), to: id("n1")))
        #expect(one.side == .right && one.start == 16 && one.end == 16 && one.code == "n1")
        // Up or down is the same, and the deleted line is left out.
        let up = try #require(diff.lineRange(from: id("l6"), to: id("l4")))
        #expect(up == diff.lineRange(from: id("l4"), to: id("l6")) && up.side == .right && up.start == 4 && up.end == 6 && up.code == "l4\nL5\nl6")
        let left = try #require(diff.lineRange(from: id("l4"), to: id("l5")))
        #expect(left.side == .left && left.start == 4 && left.end == 5 && left.code == "l4\nl5")
        // Not across lines the host does not show.
        #expect(diff.lineRange(from: id("L5"), to: id("n1"))?.end == 8)
        #expect(diff.lineRange(from: id("l10"), to: id("l10")) == nil)
        #expect(diff.lineRange(.right, 4, 6) == up && diff.lineRange(.right, 5, 16) == nil && diff.lineRange(.left, 99, 99) == nil)
    }

    @Test func threadsAreNeverOnAWrongLine() {
        let threads = [
            thread(.right, 16, "n1"), thread(.left, 5, "l5"), thread(.right, 17, "other"), thread(.right, 16, "n1", isOutdated: true),
            thread(.right, 99, "l99"), thread(.right, nil, "file"),
        ]
        let placed = diff.place(threads)
        #expect(placed.lines == [id("n1"): [threads[0]], id("l5"): [threads[1]]])
        #expect(placed.rest == Array(threads[2...]))
    }

    @Test func followsItsLinesToANewCommit() async throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repo) }
        func commit(_ lines: [String]) async throws -> String {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: repo.appendingPathComponent("a.txt"))
            _ = try await Git.run(["add", "-A"], in: repo)
            _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "x"], in: repo)
            return try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try await Git.run(["init", "-q"], in: repo)
        let lines = (1...20).map { "l\($0)" }
        let base = try await commit(lines)
        var next = lines
        next[4] = "L5"
        next[15] = "L16"
        let old = try await commit(next)
        next.insert("top", at: 0)
        next[16] = "again"
        let new = try await commit(next)

        func comment(_ side: PullRequestThread.Side, _ line: Int, _ code: String, _ commit: String) -> PendingComment {
            PendingComment(path: "a.txt", range: DiffLineRange(side: side, start: line, end: line, code: code, ids: []), commit: commit)
        }
        let stays = comment(.right, 5, "L5", old), gone = comment(.right, 16, "L16", old), left = comment(.left, 5, "l5", base)
        // Its line is the same, but too far from every change of the pull request.
        let far = comment(.right, 10, "l10", old), lost = comment(.right, 5, "L5", String(repeating: "f", count: 40))
        #expect(try await PendingComment.place([stays, gone, left], from: base, to: old, in: repo) == [stays, gone, left])
        let placed = try await PendingComment.place([stays, gone, left, far, lost], from: base, to: new, in: repo)
        #expect(placed.map(\.id) == [stays.id, left.id] && placed.map(\.line) == [6, 5] && placed[0].commit == new)
        await #expect(throws: (any Error).self) { try await PendingComment.place([stays], from: base, to: String(repeating: "e", count: 40), in: repo) }

        // Nothing is lost: what has no line goes into the text.
        var said = gone
        said.body = "Why?"
        let review = PullRequestReview(verdict: .comment, body: "Hi", sha: new, pending: [stays, said], placed: [placed[0]])
        #expect(review.comments.map(\.line) == [6] && review.comments[0].startLine == nil)
        #expect(review.body == "Hi\n\n`a.txt`, line 16:\n\n```\nL16\n```\n\nWhy?")
    }

    @Test func pendingCommentsSurviveARestart() throws {
        var state = RepoUIState(), comment = PendingComment(path: "a", range: try #require(diff.lineRange(from: id("l4"), to: id("l6"))), commit: "c")
        comment.body = "Text"
        state.setPendingComments([comment], of: "x#1")
        let read = try JSONDecoder().decode(RepoUIState.self, from: JSONEncoder().encode(state))
        #expect(read.pendingComments(of: "x#1") == [comment] && read.pendingComments(of: "x#2").isEmpty)
        state.setPendingComments([], of: "x#1")
        #expect(state.pendingReviews.isEmpty)
        #expect(comment.lines == "lines 4–6" && comment.suggestion == "```suggestion\nl4\nL5\nl6\n```")
        comment.code = "```"
        #expect(comment.suggestion.hasPrefix("````suggestion\n"))
        #expect(PullRequestReview.isComplete(.comment, body: "", hasComments: true) && !PullRequestReview.isComplete(.requestChanges, body: "", hasComments: true))
    }
}
