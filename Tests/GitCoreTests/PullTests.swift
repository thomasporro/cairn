import Foundation
import Testing
@testable import GitCore

@Test func pullArgsMatchCSharp() {
    #expect(PullCommand.args(remote: "origin", remoteBranch: nil, useRebase: false) == [
        "pull", "--verbose", "--progress", "--rebase=false", "origin",
    ])
    #expect(PullCommand.args(remote: "origin", remoteBranch: "main", useRebase: true) == [
        "pull", "--verbose", "--progress", "--rebase=true", "origin", "main",
    ])
    #expect(PullCommand.stashPushArgs() == ["stash", "push", "-m", "PULL_AUTO_STASH"])
    #expect(PullCommand.stashPopArgs == ["stash", "pop", "-q", "--index", "stash@{0}"])
}

@Test func pullWithLocalChangesStashAndDiscard() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-pull-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let bare = root.appendingPathComponent("remote.git", isDirectory: true)
    let cloneA = root.appendingPathComponent("cloneA", isDirectory: true)
    let cloneB = root.appendingPathComponent("cloneB", isDirectory: true)
    try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)

    _ = try await Git.run(["init", "--bare"], in: bare)
    _ = try await Git.run(["clone", bare.path, cloneA.path], in: root)
    _ = try await Git.run(["config", "user.name", "Test"], in: cloneA)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: cloneA)

    try Data("v1\n".utf8).write(to: cloneA.appendingPathComponent("a.txt"))
    try Data("local1\n".utf8).write(to: cloneA.appendingPathComponent("b.txt"))
    _ = try await Git.run(["add", "."], in: cloneA)
    _ = try await Git.run(["commit", "-m", "initial"], in: cloneA)
    _ = try await Git.run(["push", "-u", "origin", "HEAD"], in: cloneA)

    // Clone B pushes a commit modifying a.txt
    _ = try await Git.run(["clone", bare.path, cloneB.path], in: root)
    _ = try await Git.run(["config", "user.name", "Test"], in: cloneB)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: cloneB)
    try Data("v2\n".utf8).write(to: cloneB.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: cloneB)
    _ = try await Git.run(["commit", "-m", "remote update 1"], in: cloneB)
    _ = try await Git.run(["push"], in: cloneB)

    // Clone A has local modification to b.txt -> pull with stashAndReapply
    try Data("local-dirty\n".utf8).write(to: cloneA.appendingPathComponent("b.txt"))
    try await PullCommand.pull(
        remote: "origin",
        remoteBranch: nil,
        useRebase: true,
        localChangesAction: .stashAndReapply,
        in: cloneA
    )

    let aAfterStashPull = try String(contentsOf: cloneA.appendingPathComponent("a.txt"), encoding: .utf8)
    let bAfterStashPull = try String(contentsOf: cloneA.appendingPathComponent("b.txt"), encoding: .utf8)
    #expect(aAfterStashPull == "v2\n")
    #expect(bAfterStashPull == "local-dirty\n")

    // Clone B pushes another commit modifying b.txt; Clone A pulls with discard
    try Data("remote-b\n".utf8).write(to: cloneB.appendingPathComponent("b.txt"))
    _ = try await Git.run(["add", "b.txt"], in: cloneB)
    _ = try await Git.run(["commit", "-m", "remote update 2"], in: cloneB)
    _ = try await Git.run(["push"], in: cloneB)

    try await PullCommand.pull(
        remote: "origin",
        remoteBranch: nil,
        useRebase: false,
        localChangesAction: .discard,
        in: cloneA
    )

    let bAfterDiscardPull = try String(contentsOf: cloneA.appendingPathComponent("b.txt"), encoding: .utf8)
    #expect(bAfterDiscardPull == "remote-b\n")
}
