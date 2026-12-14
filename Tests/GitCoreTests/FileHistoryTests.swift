import Foundation
import Testing
@testable import GitCore

@Test func fileHistoryArgsMatchCSharp() {
    #expect(FileHistory.args(path: "src/a.swift") == [
        "log", "--no-show-signature", "--date-order", "-n", "10000", "--decorate=no",
        "--format=@%H%x00%P%x00%aN±%aE%x00%at%x00%s", "--follow", "--name-status", "--", "src/a.swift",
    ])
    let dir = FileHistory.args(path: "src", head: "abc", isDirectory: true)
    #expect(!dir.contains("--follow"))
    #expect(dir.suffix(3) == ["abc", "--", "src"])
}

@Test func fileHistoryFollowsRenamesLikeCSharp() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-filehistory-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let body = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
    try body.write(to: repo.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "add old"], in: repo)
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("dir"), withIntermediateDirectories: true)
    _ = try await Git.run(["mv", "old.txt", "dir/new.txt"], in: repo)
    _ = try await Git.run(["commit", "-m", "rename"], in: repo)
    try (body + "more\n").write(to: repo.appendingPathComponent("dir/new.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "edit"], in: repo)

    let versions = try await FileHistory.load(path: "dir/new.txt", in: repo)
    #expect(versions.map(\.commit.subject) == ["edit", "rename", "add old"])
    #expect(versions.map { $0.change?.status } == ["M", "R", "A"])
    #expect(versions[1].change?.originalPath == "old.txt")
    #expect(versions[1].change?.path == "dir/new.txt")
    #expect(versions[2].change?.path == "old.txt")
    #expect(versions[0].commit.author == "Test User")
    #expect(versions[0].commit.email == "t@example.com")
    #expect(versions[2].commit.parents.isEmpty)
    #expect(versions[0].commit.parents.count == 1)

    let dirVersions = try await FileHistory.load(path: "dir", isDirectory: true, in: repo)
    #expect(dirVersions.map(\.commit.subject) == ["edit", "rename"])
}
