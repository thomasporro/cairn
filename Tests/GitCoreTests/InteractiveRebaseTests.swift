import Foundation
import Testing
@testable import GitCore

@Test func interactiveRebaseTodoMatchesCSharpForEveryAction() {
    let jobs: [InteractiveRebaseJob] = [
        InteractiveRebaseJob(sha: "1111111", action: .pick),
        InteractiveRebaseJob(sha: "2222222", action: .reword, message: "Renamed commit"),
        InteractiveRebaseJob(sha: "3333333", action: .edit),
        InteractiveRebaseJob(sha: "4444444", action: .squash),
        InteractiveRebaseJob(sha: "5555555", action: .fixup),
        InteractiveRebaseJob(sha: "6666666", action: .drop),
    ]
    let expected = """
    p 1111111
    r 2222222
    e 3333333
    s 4444444
    f 5555555
    d 6666666

    """
    #expect(InteractiveRebaseCommand.generateTodo(jobs: jobs) == expected)
    #expect(InteractiveRebaseCommand.args(onto: "abc1234", autoStash: true, noVerify: false) == [
        "-c", "core.commentChar=^", "-c", "core.commentString=±", "rebase", "-i", "--autosquash", "--autostash", "abc1234",
    ])
}

@Test func interactiveRebaseNormalizesOldestCommitAndExecutesRewordFixupDrop() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-ir-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)

    try "base\n".write(to: repo.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "base"], in: repo)
    let baseSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    try "c1\n".write(to: repo.appendingPathComponent("c1.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "First feature commit"], in: repo)

    try "c2\n".write(to: repo.appendingPathComponent("c2.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Minor typo fix"], in: repo)

    try "drop\n".write(to: repo.appendingPathComponent("drop.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Accidental debug commit"], in: repo)

    var items = try await InteractiveRebaseCommand.loadCommits(onto: baseSHA, in: repo)
    #expect(items.count == 3)
    // Oldest commit (last element) cannot squash/fixup
    #expect(!items[2].canSquashOrFixup)
    items[2].action = .fixup
    InteractiveRebaseCommand.normalize(&items)
    #expect(items[2].action == .pick)

    // Reword oldest, fixup middle into oldest, drop newest
    items[2].action = .reword
    items[2].fullMessage = "Combined feature commit"
    items[1].action = .fixup
    items[0].action = .drop
    InteractiveRebaseCommand.normalize(&items)

    let jobs = InteractiveRebaseCommand.buildJobs(from: items)
    try await InteractiveRebaseCommand.start(onto: baseSHA, jobs: jobs, autoStash: true, noVerify: false, in: repo)

    // Should now have 1 commit above base with reworded message, c1 + c2 present, drop.txt absent
    let subjects = try await Git.run(["log", "--format=%s", "\(baseSHA)..HEAD"], in: repo)
        .split(whereSeparator: \.isNewline)
        .map(String.init)
    #expect(subjects == ["Combined feature commit"])
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("c1.txt").path))
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("c2.txt").path))
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("drop.txt").path))
}

/// A conflict stops the rebase; messages typed up front must still reach the commits after it.
@Test func interactiveRebaseKeepsMessagesAfterConflict() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn ir's stop-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func commit(_ text: String, _ message: String, file: String = "f") async throws {
        try Data(text.utf8).write(to: repo.appendingPathComponent(file))
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-qm", message], in: repo)
    }
    _ = try await Git.run(["init", "-q", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    try await commit("base", "base")
    let base = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    try await commit("one", "one")
    try await commit("two", "two")
    try await commit("x", "three", file: "g")

    var items = try await InteractiveRebaseCommand.loadCommits(onto: base, in: repo)
    items[2].action = .drop
    for (i, message) in [(0, "# new three"), (1, "new two")] {
        items[i].action = .reword
        items[i].fullMessage = message
    }
    await #expect(throws: (any Error).self) {
        try await InteractiveRebaseCommand.start(
            onto: base, jobs: InteractiveRebaseCommand.buildJobs(from: items), in: repo)
    }
    #expect(InProgressCommand.detect(in: repo)?.operation == .rebase)
    try await commitResolution()
    let subjects = try await Git.run(["log", "--format=%s"], in: repo).split(separator: "\n")
    #expect(subjects == ["# new three", "new two", "base"])
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git/cairn-rebase").path))

    func commitResolution() async throws {
        try Data("two".utf8).write(to: repo.appendingPathComponent("f"))
        _ = try await Git.run(["add", "f"], in: repo)
        try await InProgressCommand.continueOperation(.rebase, in: repo)
    }
}

/// Squashing keeps the messages of every squashed commit, and `squash!` commits move to their target.
@Test func interactiveRebaseCombinesSquashMessagesAndReordersAutosquash() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-ir-squash-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let messages = ["base", "one\n\nbody one", "two", "squash! one\n\nmore one", "fixup! gone", "three", "fixup! one"]
    for (i, message) in messages.enumerated() {
        try Data(message.utf8).write(to: repo.appendingPathComponent("f\(i)"))
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-qm", message], in: repo)
    }
    let base = try await Git.run(["rev-parse", "HEAD~6"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    var items = try await InteractiveRebaseCommand.loadCommits(onto: base, in: repo)
    #expect(items.map(\.commit.subject) == ["three", "fixup! gone", "two", "fixup! one", "squash! one", "one"])
    #expect(items.map(\.action) == [.pick, .pick, .pick, .fixup, .squash, .pick])

    items[0].action = .squash
    items[1].action = .drop
    InteractiveRebaseCommand.normalize(&items)
    try await InteractiveRebaseCommand.start(onto: base, jobs: InteractiveRebaseCommand.buildJobs(from: items), in: repo)
    let log = try await Git.run(["log", "--format=%B%x00", "\(base)..HEAD"], in: repo)
        .split(separator: "\0").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    #expect(log == ["two\n\nthree", "one\n\nbody one\n\nmore one"])
}
