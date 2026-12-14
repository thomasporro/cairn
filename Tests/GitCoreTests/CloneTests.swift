import Foundation
import Testing
@testable import GitCore

@Test func cloneFolderNameDefaultsFromURL() {
    #expect(CloneCommand.defaultFolderName(for: "https://github.com/pingdotgg/t3code") == "t3code")
    #expect(CloneCommand.defaultFolderName(for: "https://github.com/pingdotgg/t3code.git") == "t3code")
    #expect(CloneCommand.defaultFolderName(for: "https://github.com/pingdotgg/t3code/") == "t3code")
    #expect(CloneCommand.defaultFolderName(for: "git@github.com:pingdotgg/t3code.git") == "t3code")
    #expect(CloneCommand.defaultFolderName(for: "host:repo.git") == "repo")
    #expect(CloneCommand.defaultFolderName(for: "/tmp/backup.bundle") == "backup")
}

@Test func cloneArgsMatchCSharp() {
    #expect(CloneCommand.args(url: "u") == ["clone", "--progress", "--verbose", "u"])
    #expect(CloneCommand.args(url: "u", localName: "dir", extraArgs: "--depth 1  --single-branch") ==
        ["clone", "--progress", "--verbose", "--depth", "1", "--single-branch", "u", "dir"])
}

@Test func cloneLocalRepositoryStreamsOutputAndReturnsFolder() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-clone-\(UUID().uuidString)")
    let source = root.appendingPathComponent("source.git")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try await Git.run(["init", "-b", "main"], in: source)
    _ = try await Git.run(["config", "user.name", "T"], in: source)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: source)
    try "x\n".write(to: source.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: source)
    _ = try await Git.run(["commit", "-m", "c1"], in: source)

    let lines = LockedLines()
    let folder = try await CloneCommand.clone(url: source.path, into: root) { lines.append($0) }
    #expect(folder.lastPathComponent == "source")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("x.txt").path))
    #expect(lines.all.contains { $0.contains("Cloning into") })
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
