import Foundation
import Testing
@testable import GitCore

@Test func cherryPickAndRevertArgsMatchCSharpIncludingMultiCommitAndMainline() {
    // Single commit with default options (-x, auto-commit)
    #expect(CherryPickCommand.args(commits: ["abc1234"], noCommit: false, appendSourceToMessage: true) == [
        "cherry-pick", "-x", "abc1234",
    ])
    // Multi-commit with no-commit (-n) and without -x
    #expect(CherryPickCommand.args(commits: ["aaa1111", "bbb2222"], noCommit: true, appendSourceToMessage: false) == [
        "cherry-pick", "-n", "aaa1111", "bbb2222",
    ])
    // Merge commit with mainline (-m 2)
    #expect(CherryPickCommand.args(commits: ["mmm9999"], noCommit: false, appendSourceToMessage: true, mainline: 2) == [
        "cherry-pick", "-x", "-m", "2", "mmm9999",
    ])
    // Revert normal commit auto-commit vs no-commit
    #expect(RevertCommand.args(commit: "abc1234", autoCommit: true) == [
        "revert", "abc1234", "--no-edit",
    ])
    #expect(RevertCommand.args(commit: "abc1234", autoCommit: false) == [
        "revert", "abc1234", "--no-edit", "--no-commit",
    ])
    // Revert merge commit with mainline 1
    #expect(RevertCommand.args(commit: "mmm9999", autoCommit: true, mainline: 1) == [
        "revert", "-m", "1", "mmm9999", "--no-edit",
    ])
}

@Test func cherryPickAndRevertWorkEndToEndInGitRepo() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-cp-rev-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "v1\n".write(to: repo.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)

    // Create two commits on a feature branch
    _ = try await Git.run(["checkout", "-b", "feature"], in: repo)
    try "f1\n".write(to: repo.appendingPathComponent("f1.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Add f1"], in: repo)
    let sha1 = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    try "f2\n".write(to: repo.appendingPathComponent("f2.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Add f2"], in: repo)
    let sha2 = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    // Switch to main and multi-commit cherry-pick both commits
    _ = try await Git.run(["checkout", "main"], in: repo)
    try await CherryPickCommand.run(commits: [sha1, sha2], noCommit: false, appendSourceToMessage: true, in: repo)
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("f1.txt").path))
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("f2.txt").path))

    let pickedMsg = try await Git.run(["log", "-1", "--format=%B"], in: repo)
    #expect(pickedMsg.contains("cherry picked from commit \(sha2)"))

    // Revert the latest commit on main -> f2.txt removed
    let headSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    try await RevertCommand.run(commit: headSHA, autoCommit: true, in: repo)
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("f2.txt").path))
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("f1.txt").path))
}
