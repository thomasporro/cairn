import Foundation
import Testing
@testable import GitCore

@Test func mergeArgsMatchCSharpForAllModes() {
    #expect(MergeCommand.args(source: "feature", mode: .default) == ["merge", "--progress", "--no-edit", "feature"])
    #expect(MergeCommand.args(source: "feature", mode: .fastForward) == ["merge", "--progress", "--no-edit", "feature", "--ff-only"])
    #expect(MergeCommand.args(source: "feature", mode: .noFastForward) == ["merge", "--progress", "--no-edit", "feature", "--no-ff"])
    #expect(MergeCommand.args(source: "feature", mode: .squash) == ["merge", "--progress", "--no-edit", "feature", "--squash"])
    #expect(MergeCommand.args(source: "feature", mode: .dontCommit) == ["merge", "--progress", "--no-edit", "feature", "--no-ff", "--no-commit"])
}

@Test func mergeBranchAndDetectConflictInProgress() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-merge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Tester"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)

    let file = repo.appendingPathComponent("shared.txt")
    try "base\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "base"], in: repo)

    // Clean no-ff merge
    _ = try await Git.run(["checkout", "-b", "clean-branch"], in: repo)
    try "ok\n".write(to: repo.appendingPathComponent("clean.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "clean change"], in: repo)
    _ = try await Git.run(["checkout", "main"], in: repo)

    try await MergeCommand.merge(source: "clean-branch", mode: .noFastForward, in: repo)
    #expect(!MergeCommand.isMergeInProgress(in: repo))
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("clean.txt").path))

    // Conflicting merge
    _ = try await Git.run(["checkout", "-b", "conflict-branch"], in: repo)
    try "from branch\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "branch edit"], in: repo)

    _ = try await Git.run(["checkout", "main"], in: repo)
    try "from main\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "main edit"], in: repo)

    do {
        try await MergeCommand.merge(source: "conflict-branch", mode: .default, in: repo)
        Issue.record("Expected merge conflict")
    } catch {
        #expect(MergeCommand.isMergeInProgress(in: repo))
    }

    try await InProgressCommand.abortOperation(.merge, in: repo)
    #expect(!MergeCommand.isMergeInProgress(in: repo))
}
