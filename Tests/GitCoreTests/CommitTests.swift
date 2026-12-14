import Foundation
import Testing
@testable import GitCore

@Test func commitArgsMatchCSharp() {
    #expect(CommitCommand.args(messageFile: "/tmp/msg.txt") == [
        "commit", "--allow-empty", "--file=/tmp/msg.txt",
    ])
    #expect(CommitCommand.args(messageFile: "/tmp/msg.txt", amend: true, signOff: true, noVerify: true, resetAuthor: true) == [
        "commit", "--allow-empty", "--file=/tmp/msg.txt",
        "--signoff", "--no-verify", "--amend", "--reset-author", "--no-edit",
    ])
    #expect(CommitCommand.fullMessageArgs(ref: "HEAD") == [
        "show", "--no-show-signature", "--format=%B", "-s", "HEAD",
    ])
}

@Test func subjectLengthMeasuresFirstLineOnly() {
    #expect(CommitCommand.subjectLength(of: "") == 0)
    #expect(CommitCommand.subjectLength(of: "Short subject\n\nMuch longer body line that exceeds 72 characters easily") == 13)
}

@Test func commitsMultilineMessageVerbatimAndAmends() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-commit-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    try Data("hello\n".utf8).write(to: dir.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: dir)

    let multiline = "Add greeting\n\nParagraph 1 with `quotes` and $vars.\n- Bullet 1\n- Bullet 2"
    try await CommitCommand.commit(message: multiline, in: dir)

    let loaded = try await CommitCommand.loadFullMessage(in: dir)
    #expect(loaded == multiline)

    // Amend with updated message
    let amended = "Add greeting (amended)\n\nUpdated body"
    try await CommitCommand.commit(message: amended, amend: true, in: dir)

    let loadedAmended = try await CommitCommand.loadFullMessage(in: dir)
    #expect(loadedAmended == amended)

    // Verify commit count is still 1 (amended, not a new commit)
    let log = Log.parse(try await Git.run(Log.args(ref: nil), in: dir))
    #expect(log.count == 1)
    #expect(log[0].subject == "Add greeting (amended)")
}
