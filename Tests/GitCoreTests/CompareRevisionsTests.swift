import Foundation
import Testing
@testable import GitCore

@Test func compareArgsMatchCSharpIncludingWorkingTree() {
    #expect(CompareRevisions.revisionArgs(start: "a", end: "b") == ["a", "b"])
    #expect(CompareRevisions.revisionArgs(start: "", end: "b") == ["-R", "b"])
    #expect(CompareRevisions.revisionArgs(start: "a", end: "") == ["a"])
}

@Test func compareRevisionsAndSwapReverseDirection() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-compare-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    try "a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c1"], in: repo)
    try "b\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c2"], in: repo)
    try "a2\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

    let forward = try await CompareRevisions.load(start: "HEAD~1", end: "HEAD", in: repo)
    #expect(forward.map { "\($0.status) \($0.path)" } == ["A b.txt"])
    let swapped = try await CompareRevisions.load(start: "HEAD", end: "HEAD~1", in: repo)
    #expect(swapped.map { "\($0.status) \($0.path)" } == ["D b.txt"])

    let toWorktree = try await CompareRevisions.load(start: "HEAD", end: "", in: repo)
    #expect(toWorktree.map { "\($0.status) \($0.path)" } == ["M a.txt"])
    let diff = try await Git.run(TextDiffCommand.args(for: .revisions(base: "", target: "HEAD", file: FileChange(status: "M", path: "a.txt"))), in: repo)
    #expect(diff.contains("-a2") && diff.contains("+a"))
}
