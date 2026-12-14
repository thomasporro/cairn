import Foundation
import Testing
@testable import GitCore

@Test func rebaseArgsMatchCSharpIncludingAutoStashAndNoVerify() {
    #expect(RebaseCommand.args(onto: "main", autoStash: true, noVerify: false) == [
        "-c", "core.commentChar=^", "-c", "core.commentString=±", "rebase", "--autostash", "main",
    ])
    #expect(RebaseCommand.args(onto: "abc1234", autoStash: false, noVerify: true) == [
        "-c", "core.commentChar=^", "-c", "core.commentString=±", "rebase", "--no-verify", "abc1234",
    ])
    #expect(RebaseCommand.args(onto: "origin/main", autoStash: true, noVerify: true) == [
        "-c", "core.commentChar=^", "-c", "core.commentString=±", "rebase", "--autostash", "--no-verify", "origin/main",
    ])
}

@Test func rebaseWithAutoStashReplaysBranchAndPreservesLocalChanges() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-rebase-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "base\n".write(to: repo.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)

    // Create feature branch with one commit
    _ = try await Git.run(["checkout", "-b", "feature"], in: repo)
    try "feat\n".write(to: repo.appendingPathComponent("feat.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "feature commit"], in: repo)

    // Advance main
    _ = try await Git.run(["checkout", "main"], in: repo)
    try "main2\n".write(to: repo.appendingPathComponent("main2.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "main commit"], in: repo)
    let mainHead = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    // Switch back to feature, add dirty local edit, rebase onto main with autostash
    _ = try await Git.run(["checkout", "feature"], in: repo)
    try "feat dirty\n".write(to: repo.appendingPathComponent("feat.txt"), atomically: true, encoding: .utf8)

    try await RebaseCommand.rebase(onto: "main", autoStash: true, noVerify: false, in: repo)

    let parentOfHead = try await Git.run(["rev-parse", "HEAD^"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(parentOfHead == mainHead)
    #expect(try String(contentsOf: repo.appendingPathComponent("feat.txt"), encoding: .utf8) == "feat dirty\n")
}
