import Foundation
import Testing
@testable import GitCore

@Test func parsesDiffHunksLineNumbersAndNoNewline() {
    let raw = """
    diff --git a/hello.txt b/hello.txt
    index 1111111111111111111111111111111111111111..2222222222222222222222222222222222222222 100644
    --- a/hello.txt
    +++ b/hello.txt
    @@ -1,4 +1,4 @@
     line1
    -old2
    +new2
     line3
    -old4
    \\ No newline at end of file
    +new4
    \\ No newline at end of file
    """

    let result = TextDiffCommand.parse(raw)
    #expect(!result.isBinary)
    #expect(!result.isTooLarge)
    #expect(result.oldHash == "1111111111111111111111111111111111111111")
    #expect(result.newHash == "2222222222222222222222222222222222222222")

    guard let diff = result.textDiff else {
        Issue.record("Expected TextDiff")
        return
    }
    #expect(diff.addedLines == 2)
    #expect(diff.deletedLines == 2)
    #expect(diff.lines.count == 7)

    #expect(diff.lines[0].type == .indicator)
    #expect(diff.lines[0].content == "@@ -1,4 +1,4 @@")

    #expect(diff.lines[1].type == .normal)
    #expect(diff.lines[1].oldLineNumber == 1)
    #expect(diff.lines[1].newLineNumber == 1)
    #expect(diff.lines[1].content == "line1")

    #expect(diff.lines[2].type == .deleted)
    #expect(diff.lines[2].oldLineNumber == 2)
    #expect(diff.lines[2].newLineNumber == 0)
    #expect(diff.lines[2].content == "old2")

    #expect(diff.lines[3].type == .added)
    #expect(diff.lines[3].oldLineNumber == 0)
    #expect(diff.lines[3].newLineNumber == 2)
    #expect(diff.lines[3].content == "new2")

    #expect(diff.lines[4].type == .normal)
    #expect(diff.lines[4].oldLineNumber == 3)
    #expect(diff.lines[4].newLineNumber == 3)

    #expect(diff.lines[5].type == .deleted)
    #expect(diff.lines[5].oldLineNumber == 4)
    #expect(diff.lines[5].noNewLineEndOfFile == true)

    #expect(diff.lines[6].type == .added)
    #expect(diff.lines[6].newLineNumber == 4)
    #expect(diff.lines[6].noNewLineEndOfFile == true)

    let rows = diff.sideBySideRows()
    #expect(rows.count == 5)
    #expect(rows[2].old?.content == "old2")
    #expect(rows[2].new?.content == "new2")
    #expect(rows[4].old?.noNewLineEndOfFile == true)
    #expect(rows[4].new?.noNewLineEndOfFile == true)
}

@Test func detectsBinaryAndTooLargeDiffs() {
    let binaryRaw = """
    diff --git a/img.png b/img.png
    index 1111111..2222222 100644
    Binary files a/img.png and b/img.png differ
    """
    let binResult = TextDiffCommand.parse(binaryRaw)
    #expect(binResult.isBinary)
    #expect(binResult.textDiff == nil)

    let bigRaw = String(repeating: "+line\n", count: 100)
    let largeResult = TextDiffCommand.parse(bigRaw, maxBytes: 50)
    #expect(largeResult.isTooLarge)
    #expect(largeResult.textDiff == nil)
}

@Test func diffCommandArgsMatchCSharp() {
    let untracked = LocalChange(index: .none, workTree: .untracked, path: "new.swift")
    #expect(TextDiffCommand.args(for: .local(untracked, isStaged: false)) == [
        "diff", "--no-color", "--no-ext-diff", "--full-index", "--patch",
        "--unified=4", "--no-index", "--", "/dev/null", "new.swift",
    ])

    let staged = LocalChange(index: .modified, workTree: .none, path: "app.swift")
    #expect(TextDiffCommand.args(for: .local(staged, isStaged: true), ignoreWhitespace: true) == [
        "diff", "--no-color", "--no-ext-diff", "--full-index", "--patch",
        "--ignore-space-change", "--ignore-blank-lines",
        "--unified=4", "--cached", "--", "app.swift",
    ])

    let rootCommit = Commit(
        sha: String(repeating: "a", count: 40),
        parents: [],
        refs: [],
        author: "A",
        email: "a@b",
        date: Date(timeIntervalSince1970: 0),
        subject: "init"
    )
    let file = FileChange(status: "A", path: "README.md")
    #expect(TextDiffCommand.args(for: .commit(rootCommit, file)) == [
        "diff", "--no-color", "--no-ext-diff", "--full-index", "--patch",
        "--unified=4", TextDiffCommand.emptyTreeSHA1, rootCommit.sha, "--", "README.md",
    ])
}
