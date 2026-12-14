import Foundation
import Testing
@testable import GitCore

@Test func stashPushArgsMatchCSharpForUntrackedOnlyStagedAndPaths() {
    #expect(StashCommand.pushArgs(message: "WIP", includeUntracked: true, keepIndex: false) == [
        "stash", "push", "--include-untracked", "-m", "WIP",
    ])
    #expect(StashCommand.pushArgs(message: "", includeUntracked: false, keepIndex: true) == [
        "stash", "push", "--keep-index",
    ])
    #expect(StashCommand.pushOnlyStagedArgs(message: "staged work", keepIndex: false) == [
        "stash", "push", "--staged", "-m", "staged work",
    ])
    #expect(StashCommand.pushOnlyStagedArgs(message: "", keepIndex: true) == [
        "stash", "push", "--staged", "--keep-index",
    ])
    #expect(StashCommand.pushPathsArgs(message: "subset", paths: ["a.txt", "b.txt"], keepIndex: false) == [
        "stash", "push", "--include-untracked", "-m", "subset", "--", "a.txt", "b.txt",
    ])
    #expect(StashCommand.applyArgs(name: "stash@{0}", restoreIndex: true) == [
        "stash", "apply", "-q", "--index", "stash@{0}",
    ])
    #expect(StashCommand.applyArgs(name: "stash@{0}", restoreIndex: false) == [
        "stash", "apply", "-q", "stash@{0}",
    ])
    #expect(StashCommand.popArgs(name: "stash@{1}") == ["stash", "pop", "-q", "--index", "stash@{1}"])
    #expect(StashCommand.dropArgs(name: "stash@{1}") == ["stash", "drop", "-q", "stash@{1}"])
    #expect(StashCommand.clearArgs() == ["stash", "clear"])
}

@Test func stashPushUntrackedAndOnlyStagedWorkInGitRepo() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-stash-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "base\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "base\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)

    // Stage a.txt, modify b.txt unstaged, add untracked c.txt
    try "staged\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "a.txt"], in: repo)
    try "unstaged\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try "new\n".write(to: repo.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)

    // Stash only staged -> a.txt cleaned, b.txt & c.txt remain
    try await StashCommand.push(
        message: "Only staged",
        includeUntracked: false,
        onlyStaged: true,
        afterMode: .discard,
        in: repo
    )
    let afterOnlyStaged = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(!afterOnlyStaged.contains(where: { $0.path == "a.txt" }))
    #expect(afterOnlyStaged.contains(where: { $0.path == "b.txt" }))
    #expect(afterOnlyStaged.contains(where: { $0.path == "c.txt" }))

    // Stash remaining including untracked -> working tree completely clean
    try await StashCommand.push(
        message: "Rest with untracked",
        includeUntracked: true,
        onlyStaged: false,
        afterMode: .discard,
        in: repo
    )
    let afterAll = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(afterAll.isEmpty)

    let stashList = try await Git.run(["stash", "list"], in: repo)
    #expect(stashList.contains("Rest with untracked"))
    #expect(stashList.contains("Only staged"))
}
