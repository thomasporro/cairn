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
    #expect(StashCommand.pushPathsArgs(message: "subset", pathspecFile: "/tmp/p", keepIndex: false) == [
        "--literal-pathspecs", "stash", "push", "--include-untracked", "-m", "subset",
        "--pathspec-from-file=/tmp/p", "--pathspec-file-nul",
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
        .appendingPathComponent("cairn-stash-\(UUID().uuidString)")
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

    // QueryStashes parser & change loading (including untracked 3rd parent!)
    let parsed = try await StashList.load(in: repo)
    #expect(parsed.count == 2)
    #expect(parsed[0].name == "stash@{0}")
    #expect(parsed[0].subject.contains("Rest with untracked"))
    #expect(parsed[0].parents.count == 3)
    #expect(parsed[1].name == "stash@{1}")
    #expect(parsed[1].subject.contains("Only staged"))

    let stash0Changes = try await StashList.loadChanges(for: parsed[0], in: repo)
    #expect(stash0Changes.contains(where: { $0.file.path == "b.txt" && !$0.isUntracked }))
    #expect(stash0Changes.contains(where: { $0.file.path == "c.txt" && $0.isUntracked }))

    // Diff loading for an untracked stashed file works via DiffTarget.revisions
    let untrackedFile = try #require(stash0Changes.first(where: { $0.file.path == "c.txt" }))
    let diffResult = await TextDiffCommand.load(for: untrackedFile.diffTarget, in: repo)
    #expect(diffResult.textDiff?.addedLines == 1)

    // Pop stash@{0}, drop remaining, verify clear
    try await StashCommand.pop(name: "stash@{0}", in: repo)
    let afterPop = try await StashList.load(in: repo)
    #expect(afterPop.count == 1)
    try await StashCommand.clear(in: repo)
    let afterClear = try await StashList.load(in: repo)
    #expect(afterClear.isEmpty)
}

@Test func dropAndPopFollowTheStashWhenNamesShift() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-stash-shift-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    for args in [["init", "-q"], ["config", "user.name", "T"], ["config", "user.email", "t@example.com"],
                 ["config", "commit.gpgsign", "false"]] {
        _ = try await Git.run(args, in: repo)
    }
    let file = repo.appendingPathComponent("a.txt")
    func stash(_ text: String) async throws {
        try text.write(to: file, atomically: true, encoding: .utf8)
        _ = try await Git.run(["stash", "push", "-m", text], in: repo)
    }
    try "base".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "."], in: repo)
    _ = try await Git.run(["commit", "-qm", "base"], in: repo)
    for text in ["one", "two", "three"] { try await stash(text) }
    let shown = try await StashList.load(in: repo)
    try await stash("made in Terminal")

    try await StashCommand.drop([shown[0], shown[2]], in: repo)
    let left = try await StashList.load(in: repo)
    #expect(left.map(\.subject).map { $0.hasSuffix("Terminal") } == [true, false])
    #expect(left.last?.sha == shown[1].sha)
    try await StashCommand.drop([shown[0]], in: repo)
    #expect(try await StashList.load(in: repo).count == 2)

    try await StashCommand.pop(shown[1], in: repo)
    #expect(try String(contentsOf: file, encoding: .utf8) == "two")
    await #expect(throws: GitError.self) { try await StashCommand.pop(shown[1], in: repo) }
}

@Test func stashListParserReadsNameMessageDateAndParents() {
    let raw = [
        "1111111111111111111111111111111111111111\n2222222222222222222222222222222222222222 3333333333333333333333333333333333333333 4444444444444444444444444444444444444444\n1700000100\nstash@{0}\nOn main: WIP layout tweaks\nSecond line\n",
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb cccccccccccccccccccccccccccccccccccccccc\n1700000000\nstash@{1}\nWIP on feature: quick save\n",
    ].joined(separator: "\0")

    let stashes = StashList.parse(raw)
    #expect(stashes.count == 2)
    #expect(stashes[0].sha == "1111111111111111111111111111111111111111")
    #expect(stashes[0].parents.count == 3)
    #expect(stashes[0].name == "stash@{0}")
    #expect(stashes[0].date == Date(timeIntervalSince1970: 1700000100))
    #expect(stashes[0].subject == "On main: WIP layout tweaks")
    #expect(stashes[0].message.contains("Second line"))
    #expect(stashes[1].name == "stash@{1}")
    #expect(stashes[1].parents.count == 2)
}

@Test func keepAllWithNothingStashedLeavesOlderStash() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("keepall-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    let file = repo.appendingPathComponent("a")
    for args in [["init", "-q"], ["config", "user.name", "T"], ["config", "user.email", "t@example.com"]] {
        _ = try await Git.run(args, in: repo)
    }
    try Data("old".utf8).write(to: file)
    _ = try await Git.run(["add", "a"], in: repo)
    _ = try await Git.run(["commit", "-qm", "c"], in: repo)
    try Data("stashed".utf8).write(to: file)
    _ = try await Git.run(["stash", "push"], in: repo)
    try Data("x".utf8).write(to: repo.appendingPathComponent("new"))
    try await StashCommand.push(message: "", includeUntracked: false, onlyStaged: false, afterMode: .keepAll, in: repo)
    #expect(try String(contentsOf: file, encoding: .utf8) == "old")
}

@Test func branchFromStashMovesTheChangesAndRemovesTheStash() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-stash-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    let file = repo.appendingPathComponent("a.txt")
    func commit(_ text: String) async throws {
        try text.write(to: file, atomically: true, encoding: .utf8)
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-m", text], in: repo)
    }
    try await commit("base")
    try "stashed".write(to: file, atomically: true, encoding: .utf8)
    try await StashCommand.push(message: "older", includeUntracked: true, onlyStaged: false, afterMode: .discard, in: repo)
    try await commit("moved on")
    try "newer".write(to: file, atomically: true, encoding: .utf8)
    try await StashCommand.push(message: "newer", includeUntracked: true, onlyStaged: false, afterMode: .discard, in: repo)

    try await StashCommand.createBranch(from: "stash@{1}", branch: "rescue", in: repo)
    #expect(try await Git.run(["branch", "--show-current"], in: repo) == "rescue\n")
    #expect(try await Git.run(["log", "-1", "--format=%s"], in: repo) == "base\n")
    #expect(try String(contentsOf: file, encoding: .utf8) == "stashed")
    #expect(try await StashList.load(in: repo).map(\.subject).allSatisfy { $0.hasSuffix("newer") })
}

@Test func newBranchNamesAreCheckedBeforeGitRuns() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false),
        Branch(ref: "refs/remotes/origin/dev", name: "origin/dev", isRemote: true),
    ]
    #expect(RefName.problem(withNewBranch: "main", existing: branches)?.contains("already exists") == true)
    #expect(RefName.problem(withNewBranch: "dev", existing: branches) == nil)
    #expect(RefName.problem(withNewBranch: "feature/ok", existing: branches) == nil)
    for bad in ["two words", "-x", "a..b", "HEAD", "a.lock"] {
        #expect(RefName.problem(withNewBranch: bad, existing: branches) != nil)
    }
}
