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
        .appendingPathComponent("sourcegit-ir-test-\(UUID().uuidString)")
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
