import Foundation
import Testing
@testable import GitCore

@Test func gcCommandUsesExpectedArgs() {
    #expect(GCCommand.args == ["gc", "--prune=now"])
}

@Test func gcCommandPacksObjectsInRepository() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-gc-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-q"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    try "hello\n".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "README.md"], in: dir)
    _ = try await Git.run(["commit", "-q", "-m", "Initial commit"], in: dir)

    // Create a loose blob object that becomes unreachable and should be pruned.
    let looseFile = dir.appendingPathComponent("loose.txt")
    try "unreachable\n".write(to: looseFile, atomically: true, encoding: .utf8)
    let unreachableSHA = try await Git.run(["hash-object", "-w", looseFile.path], in: dir)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    try FileManager.default.removeItem(at: looseFile)
    #expect(!unreachableSHA.isEmpty)

    try await GCCommand.run(in: dir)

    let packDir = dir.appendingPathComponent(".git/objects/pack")
    let packFiles = (try? FileManager.default.contentsOfDirectory(atPath: packDir.path)) ?? []
    #expect(packFiles.contains { $0.hasSuffix(".pack") })

    let fsck = try await Git.runCapture(["fsck", "--full"], in: dir)
    #expect(fsck.exitCode == 0)
}

@Test func gcCommandStreamingSucceedsInRepository() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-gc-stream-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-q"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    try "content\n".write(to: dir.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "file.txt"], in: dir)
    _ = try await Git.run(["commit", "-q", "-m", "Add file"], in: dir)

    try await GCCommand.run(in: dir) { _ in }

    let fsck = try await Git.runCapture(["fsck", "--full"], in: dir)
    #expect(fsck.exitCode == 0)
}
