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
        .appendingPathComponent("cairn-commit-\(UUID().uuidString)", isDirectory: true)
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

// MARK: - S-076 commit options

@Test func resetAuthorNeedsAmend() {
    var options = AmendOptions()
    options.resetAuthor = true
    #expect(!options.resetAuthor)
    options.isOn = true
    options.resetAuthor = true
    #expect(options.resetAuthor)
    options.isOn = false
    options.isOn = true
    #expect(!options.resetAuthor)
    #expect(!CommitCommand.args(messageFile: "m", amend: false, resetAuthor: true).contains("--reset-author"))
}

@Test func commitOptionsAreSavedPerRepository() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-options-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = RepoUIStateStore(fileURL: file)
    try store.save(RepoUIState(signsOffCommits: true, skipsCommitHooks: true), for: "/tmp/a")
    try store.save(RepoUIState(), for: "/tmp/b")
    let a = RepoUIStateStore(fileURL: file).load(for: "/tmp/a"), b = store.load(for: "/tmp/b")
    #expect(a.signsOffCommits && a.skipsCommitHooks)
    #expect(!b.signsOffCommits && !b.skipsCommitHooks)
    let old = try JSONDecoder().decode(RepoUIState.self, from: Data("{}".utf8))
    #expect(!old.signsOffCommits && !old.skipsCommitHooks)
}

@Test func signOffSkipHooksAndResetAuthorReachGit() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-options-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = try await Git.run(["init"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    _ = try await Git.run(["config", "commit.gpgsign", "false"], in: dir)
    _ = try await Git.run(["commit", "--allow-empty", "--author=Other <other@example.com>", "-m", "Theirs"], in: dir)

    try await CommitCommand.commit(message: "Mine now", amend: true, signOff: true, resetAuthor: true, in: dir)
    #expect(try await CommitCommand.loadFullMessage(in: dir) == "Mine now\n\nSigned-off-by: Test <test@example.com>")
    let author = try await Git.run(["log", "-1", "--format=%an"], in: dir)
    #expect(author.trimmingCharacters(in: .whitespacesAndNewlines) == "Test")

    let hook = dir.appendingPathComponent(".git/hooks/pre-commit")
    try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
    await #expect(throws: (any Error).self) { try await CommitCommand.commit(message: "Stopped", in: dir) }
    try await CommitCommand.commit(message: "Through", noVerify: true, in: dir)
    #expect(try await CommitCommand.loadFullMessage(in: dir) == "Through")
}

@Test func recentCommitMessagesKeepTheLastTenNewestFirst() throws {
    var state = RepoUIState()
    for i in 1...12 { state.addRecentCommitMessage("Message \(i)\r\n\r\nBody\r\n") }
    #expect(state.recentCommitMessages.count == 10)
    #expect(state.recentCommitMessages.first == "Message 12\n\nBody")
    #expect(state.recentCommitMessages.last == "Message 3\n\nBody")
    state.addRecentCommitMessage(" Message 5\n\nBody\n")
    #expect(state.recentCommitMessages.prefix(2) == ["Message 5\n\nBody", "Message 12\n\nBody"])
    #expect(state.recentCommitMessages.count == 10)
    state.addRecentCommitMessage(" \n")
    #expect(state.recentCommitMessages.count == 10)
    let decoded = try JSONDecoder().decode(RepoUIState.self, from: JSONEncoder().encode(state))
    #expect(decoded.recentCommitMessages == state.recentCommitMessages)
    #expect(try JSONDecoder().decode(RepoUIState.self, from: Data("{}".utf8)).recentCommitMessages.isEmpty)
}
