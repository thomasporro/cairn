import Foundation
import Testing
@testable import GitCore

@Test func discardArgsMatchCSharp() {
    #expect(DiscardCommand.restoreArgs(pathspecFile: "/tmp/p.txt") == [
        "--literal-pathspecs", "restore", "--progress", "--worktree", "--recurse-submodules", "--pathspec-from-file=/tmp/p.txt", "--pathspec-file-nul",
    ])
    #expect(DiscardCommand.cleanArgs(includeUntracked: true, includeIgnored: false) == ["clean", "-qfd"])
    #expect(DiscardCommand.cleanArgs(includeUntracked: false, includeIgnored: true) == ["clean", "-qfdX"])
    #expect(DiscardCommand.cleanArgs(includeUntracked: true, includeIgnored: true) == ["clean", "-qfdx"])
    #expect(DiscardCommand.cleanArgs(includeUntracked: false, includeIgnored: false) == nil)
}

@Test func discardRestoresTrackedAndRemovesUntrackedFiles() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-discard-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    let trackedURL = dir.appendingPathComponent("tracked.txt")
    try Data("original\n".utf8).write(to: trackedURL)
    _ = try await Git.run(["add", "tracked.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "init"], in: dir)

    // Modify tracked file and create untracked file
    let untrackedURL = dir.appendingPathComponent("untracked.txt")
    try Data("dirty\n".utf8).write(to: trackedURL)
    try Data("temp\n".utf8).write(to: untrackedURL)

    let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
    #expect(changes.count == 2)

    try await DiscardCommand.discard(changes, in: dir)

    let trackedContent = try String(contentsOf: trackedURL, encoding: .utf8)
    #expect(trackedContent == "original\n")
    #expect(!FileManager.default.fileExists(atPath: untrackedURL.path))

    let after = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
    #expect(after.isEmpty)
}
