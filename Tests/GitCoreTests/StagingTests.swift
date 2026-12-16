import Foundation
import Testing
@testable import GitCore

@Test func stageAndUnstageArgsMatchCSharp() {
    #expect(Staging.stageArgs(pathspecFile: "/tmp/spec.txt") == [
        "--literal-pathspecs", "add", "--force", "--verbose", "--pathspec-from-file=/tmp/spec.txt", "--pathspec-file-nul",
    ])
    #expect(Staging.unstageArgs(pathspecFile: "/tmp/spec.txt") == [
        "--literal-pathspecs", "restore", "--staged", "--pathspec-from-file=/tmp/spec.txt", "--pathspec-file-nul",
    ])
}

@Test func nextSelectionMovesToNextFile() {
    let items = [
        LocalChange(index: .none, workTree: .modified, path: "a.swift"),
        LocalChange(index: .none, workTree: .modified, path: "b.swift"),
        LocalChange(index: .none, workTree: .modified, path: "c.swift"),
    ]
    #expect(Staging.nextSelection(afterRemoving: ["a.swift"], from: items) == "b.swift")
    #expect(Staging.nextSelection(afterRemoving: ["b.swift"], from: items) == "c.swift")
    #expect(Staging.nextSelection(afterRemoving: ["c.swift"], from: items) == "b.swift")
    #expect(Staging.nextSelection(afterRemoving: ["a.swift", "b.swift", "c.swift"], from: items) == nil)
}

@Test func stageAndUnstageMoveFilesInGitRepo() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-stage-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    try Data("v1\n".utf8).write(to: dir.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "init"], in: dir)

    // Modify a.txt and create b.txt
    try Data("v2\n".utf8).write(to: dir.appendingPathComponent("a.txt"))
    try Data("new\n".utf8).write(to: dir.appendingPathComponent("b.txt"))

    let before = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
    #expect(before.filter(\.isUnstaged).count == 2)
    #expect(before.filter(\.isStaged).isEmpty)

    // Stage all
    try await Staging.stage(before.filter(\.isUnstaged), in: dir)
    let afterStage = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
    #expect(afterStage.filter(\.isUnstaged).isEmpty)
    #expect(afterStage.filter(\.isStaged).count == 2)

    // Unstage all
    try await Staging.unstage(afterStage.filter(\.isStaged), in: dir)
    let afterUnstage = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
    #expect(afterUnstage.filter(\.isUnstaged).count == 2)
    #expect(afterUnstage.filter(\.isStaged).isEmpty)
}
