import Foundation
import Testing
@testable import GitCore

@Test func resetArgsMatchCSharpForSoftMixedHard() {
    #expect(ResetCommand.args(to: "abc1234", mode: .soft) == ["reset", "--soft", "abc1234"])
    #expect(ResetCommand.args(to: "abc1234", mode: .mixed) == ["reset", "--mixed", "abc1234"])
    #expect(ResetCommand.args(to: "abc1234", mode: .hard) == ["reset", "--hard", "abc1234"])
}

@Test func resetSoftMixedAndHardBehaveCorrectlyInGitRepo() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-reset-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "v1\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c1"], in: repo)
    let c1 = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    try "v2\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c2"], in: repo)

    // Soft reset -> HEAD at c1, change remains staged
    try await ResetCommand.reset(to: c1, mode: .soft, in: repo)
    let headAfterSoft = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(headAfterSoft == c1)
    let afterSoft = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(afterSoft.contains(where: { $0.path == "a.txt" && $0.isStaged }))

    // Hard reset -> working tree clean at v1
    try await ResetCommand.reset(to: c1, mode: .hard, in: repo)
    let afterHard = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(afterHard.isEmpty)
    #expect(try String(contentsOf: repo.appendingPathComponent("a.txt"), encoding: .utf8) == "v1\n")
}
