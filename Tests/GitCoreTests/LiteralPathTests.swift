import Foundation
import Testing
@testable import GitCore

/// `[id].txt` is also a glob that matches `i.txt`; only the picked file may change.
@Test func globLikeNamesTouchOnlyThatFile() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("literal-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: repo.appendingPathComponent(name))
    }
    func read(_ name: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(name), encoding: .utf8)
    }
    func status() async throws -> [LocalChange] {
        LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    }
    for args in [["init", "-q"], ["config", "user.name", "T"], ["config", "user.email", "t@example.com"]] {
        _ = try await Git.run(args, in: repo)
    }
    for name in ["[id].txt", "i.txt"] { try write(name, "old") }
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-qm", "c"], in: repo)
    for name in ["[id].txt", "i.txt"] { try write(name, "new") }

    let target = try #require(try await status().first { $0.path == "[id].txt" })
    try await Staging.stage([target], in: repo)
    #expect(try await status().filter { $0.index != .none }.map(\.path) == ["[id].txt"])
    try await Staging.unstage([target], in: repo)
    #expect(try await status().allSatisfy { $0.index == .none })

    try await StashCommand.push(message: "", includeUntracked: true, onlyStaged: false, afterMode: .discard,
                                selectedPaths: ["[id].txt"], in: repo)
    #expect(try read("i.txt") == "new")
    #expect(try read("[id].txt") == "old")
    try await StashCommand.pop(name: "stash@{0}", in: repo)

    try await DiscardCommand.discard([target], in: repo)
    #expect(try read("i.txt") == "new")
    #expect(try read("[id].txt") == "old")
}

@Test func discardRemovesDanglingLinksAndNestedRepositories() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("dangling-\(UUID().uuidString)")
    let nested = repo.appendingPathComponent("nested")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    for args in [["config", "user.name", "T"], ["config", "user.email", "t@example.com"], ["commit", "-q", "--allow-empty", "-m", "c"]] {
        _ = try await Git.run(args, in: repo)
    }
    _ = try await Git.run(["init", "-q"], in: nested)
    try Data("x".utf8).write(to: nested.appendingPathComponent("f"))
    let link = repo.appendingPathComponent("link").path
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "gone")

    try await DiscardCommand.discard([LocalChange(index: .none, workTree: .untracked, path: "link")], in: repo)
    #expect(throws: (any Error).self) { try FileManager.default.destinationOfSymbolicLink(atPath: link) }
    try await DiscardCommand.discardAll(in: repo)
    #expect(!FileManager.default.fileExists(atPath: nested.path))
}

/// `git clean` leaves a folder with its own `.git`, so the new place of the submodule would stay behind.
@Test func discardAllPutsAMovedSubmoduleBack() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("moved-sub-\(UUID().uuidString)")
    let sub = root.appendingPathComponent("sub"), repo = root.appendingPathComponent("repo")
    for url in [sub, repo] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(at: root) }
    for url in [sub, repo] {
        for args in [["init", "-q"], ["config", "user.name", "T"], ["config", "user.email", "t@example.com"],
                     ["commit", "-q", "--allow-empty", "-m", "c"]] {
            _ = try await Git.run(args, in: url)
        }
    }
    _ = try await Git.run(Submodules.addArgs(url: sub.path, path: "old"), in: repo)
    _ = try await Git.run(["commit", "-qm", "sub"], in: repo)
    _ = try await Git.run(["mv", "old", "new"], in: repo)

    try await DiscardCommand.discardAll(in: repo)
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("new").path))
    #expect(try await Git.run(["status", "--porcelain"], in: repo).isEmpty)
}
