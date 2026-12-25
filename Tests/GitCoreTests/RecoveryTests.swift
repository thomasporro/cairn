import Foundation
import Testing
@testable import GitCore

private func tempDir(_ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.resolvingSymlinksInPath()
}

private func makeRepo() async throws -> URL {
    let dir = try tempDir("recovery")
    _ = try await Git.run(["init", "-q", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    try write("a.txt", "one\n", in: dir)
    try write(".gitignore", "*.log\n", in: dir)
    _ = try await Git.run(["add", "."], in: dir)
    _ = try await Git.run(["commit", "-q", "-m", "init"], in: dir)
    return dir
}

private func write(_ path: String, _ text: String, in dir: URL) throws {
    let url = dir.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func read(_ path: String, in dir: URL) -> String? {
    try? String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
}

private func makeStore(maxFileSize: Int64 = 50 * 1024 * 1024) throws -> RecoveryStore {
    var settings = RecoveryStore.Settings()
    settings.isEnabled = true
    settings.maxFileSize = maxFileSize
    // Without a copy in time the action goes on: on a busy machine that looked like a missing copy.
    settings.timeout = .seconds(120)
    return RecoveryStore(root: try tempDir("snapshots"), settings: settings)
}

/// What the user's repository loses on its own: unreachable objects, reflogs.
private func forgetEverything(in repo: URL) async throws {
    _ = try await Git.run(["reflog", "expire", "--expire=now", "--expire-unreachable=now", "--all"], in: repo)
    _ = try await Git.run(["gc", "--prune=now", "-q"], in: repo)
}

@Test func recoveryPlanSpotsCommandsThatLoseWork() throws {
    #expect(RecoveryPlan.parse(["--literal-pathspecs", "restore", "--worktree", "--", "a.txt"])?.files == .paths(["a.txt"]))
    #expect(RecoveryPlan.parse(["restore", "--staged", "--", "a.txt"]) == nil)
    #expect(RecoveryPlan.parse(["reset", "--hard", "HEAD~1"])?.files == .all)
    #expect(RecoveryPlan.parse(["reset", "--soft", "HEAD~1"]) == nil)
    #expect(RecoveryPlan.parse(["clean", "-qfd"])?.files == .all)
    #expect(RecoveryPlan.parse(["clean", "-qfdX"]) == nil)
    #expect(RecoveryPlan.parse(["checkout", "--force", "main"])?.files == .all)
    #expect(RecoveryPlan.parse(["checkout", "main"]) == nil)
    #expect(RecoveryPlan.parse(["checkout", "-b", "x", "main", "--"]) == nil)
    #expect(RecoveryPlan.parse(["checkout", "-B", "x", "origin/x", "--"])?.refs == [.init(rev: "refs/heads/x", restoreAs: "x-before-overwrite")])
    #expect(RecoveryPlan.parse(["branch", "-D", "feature"])?.refs == [.init(rev: "refs/heads/feature", restoreAs: "feature")])
    #expect(RecoveryPlan.parse(["branch", "-d", "-r", "origin/feature"])?.refs == [.init(rev: "refs/remotes/origin/feature", restoreAs: "feature")])
    #expect(RecoveryPlan.parse(["branch", "feature"]) == nil)
    #expect(RecoveryPlan.parse(["stash", "drop", "-q", "stash@{2}"])?.refs == [.init(rev: "stash@{2}", restoreAs: "")])
    #expect(RecoveryPlan.parse(["stash", "clear"])?.allStashes == true)
    #expect(RecoveryPlan.parse(["stash", "push", "-m", "x"]) == nil)
    #expect(RecoveryPlan.parse(["worktree", "remove", "-f", "/tmp/wt"])?.worktree == "/tmp/wt")
    #expect(RecoveryPlan.parse(["worktree", "remove", "/tmp/wt"]) == nil)
    #expect(RecoveryPlan.parse(["push", "--progress", "--force-with-lease", "origin", "refs/heads/a:refs/heads/b"])?.refs
        == [.init(rev: "refs/remotes/origin/b", restoreAs: "b-before-push")])
    #expect(RecoveryPlan.parse(["push", "origin", "--delete", "b"])?.title == "Delete Remote Branch origin/b")
    #expect(RecoveryPlan.parse(["push", "origin", "refs/heads/a:refs/heads/a"]) == nil)
    #expect(RecoveryPlan.parse(["push", "origin", "--delete", "refs/tags/v1"]) == nil)
    #expect(RecoveryPlan.parse(["merge", "--abort"])?.files == .all)
    #expect(RecoveryPlan.parse(["fetch", "--force", "origin"]) == nil)
}

@Test func recoveryPlanReadsPathspecFiles() throws {
    let dir = try tempDir("pathspec")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("p")
    try Data("a.txt\0dir/b c.txt\0".utf8).write(to: file)
    let plan = RecoveryPlan.parse(DiscardCommand.restoreArgs(pathspecFile: file.path))
    #expect(plan?.files == .paths(["a.txt", "dir/b c.txt"]))
}

@Test func recoverySavesDiscardedFilesButNotIgnoredOrBigOnes() async throws {
    let repo = try await makeRepo()
    let store = try makeStore(maxFileSize: 100)
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: store.root) }

    try write("a.txt", "two\n", in: repo)
    try write("new/b.txt", "new file\n", in: repo)
    try write("debug.log", "ignored\n", in: repo)
    try write("big.bin", String(repeating: "x", count: 500), in: repo)
    try write("other.txt", "not discarded\n", in: repo)

    let plan = RecoveryPlan(title: "Discard Changes", files: .paths(["a.txt", "new/", "big.bin", "gone.txt"]))
    let saved = try #require(try await store.capture(plan, in: repo))
    #expect(saved.skipped.map(\.path) == ["big.bin"])

    // Nothing lands in the user's repository.
    #expect(try await Git.run(["for-each-ref"], in: repo).contains("snapshots") == false)

    let listed = await store.snapshots(forRepoAt: repo)
    #expect(listed.map(\.id) == [saved.id])
    #expect(listed.first?.title == "Discard Changes")
    let files = await store.files(of: saved, forRepoAt: repo)
    #expect(Set(files.map(\.path)) == ["a.txt", "new/b.txt"])

    // Discard, then put it all back.
    _ = try await Git.run(["checkout", "--", "a.txt"], in: repo)
    try FileManager.default.removeItem(at: repo.appendingPathComponent("new"))
    try await store.restore(files.map(\.path), from: saved, into: repo)
    #expect(read("a.txt", in: repo) == "two\n")
    #expect(read("new/b.txt", in: repo) == "new file\n")
    // Restore leaves the index alone.
    #expect(try await Git.run(["diff", "--cached", "--name-only"], in: repo).isEmpty)

    // Restore saved what it replaced first.
    let after = await store.snapshots(forRepoAt: repo)
    #expect(after.first?.title == "Before Restore")
}

@Test func recoveryCopySurvivesGCInTheRepository() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: store.root) }

    // A staged blob lives only in the user's objects, and only the index points at it.
    try write("staged.txt", "staged only\n", in: repo)
    _ = try await Git.run(["add", "staged.txt"], in: repo)
    try write("a.txt", "edited\n", in: repo)
    let saved = try #require(try await store.capture(RecoveryPlan(title: "Reset", files: .all), in: repo))

    _ = try await Git.run(["reset", "--hard", "-q"], in: repo)
    try await forgetEverything(in: repo)
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("staged.txt").path) == false)

    try await store.restore(["staged.txt", "a.txt"], from: saved, into: repo)
    #expect(read("staged.txt", in: repo) == "staged only\n")
    #expect(read("a.txt", in: repo) == "edited\n")

    let data = try await store.contents(of: "staged.txt", in: saved, staged: true, forRepoAt: repo)
    #expect(String(decoding: data, as: UTF8.self) == "staged only\n")
}

@Test func recoveryBringsBackADeletedBranchAndStash() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: store.root) }

    _ = try await Git.run(["checkout", "-q", "-b", "feature"], in: repo)
    try write("f.txt", "feature\n", in: repo)
    _ = try await Git.run(["add", "f.txt"], in: repo)
    _ = try await Git.run(["commit", "-q", "-m", "feature work"], in: repo)
    let tip = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    _ = try await Git.run(["checkout", "-q", "main"], in: repo)

    try write("a.txt", "stashed\n", in: repo)
    _ = try await Git.run(["stash", "push", "-q", "-m", "my stash"], in: repo)

    let branchPlan = try #require(RecoveryPlan.parse(BranchCommand.deleteLocalArgs(name: "feature", force: true)))
    let branchCopy = try #require(try await store.capture(branchPlan, in: repo))
    let stashPlan = try #require(RecoveryPlan.parse(StashCommand.dropArgs(name: "stash@{0}")))
    let stashCopy = try #require(try await store.capture(stashPlan, in: repo))
    #expect(stashCopy.refs.first?.subject?.contains("my stash") == true)

    _ = try await Git.run(BranchCommand.deleteLocalArgs(name: "feature", force: true), in: repo)
    _ = try await Git.run(StashCommand.dropArgs(name: "stash@{0}"), in: repo)
    try await forgetEverything(in: repo)
    #expect((try? await Git.run(["cat-file", "-e", tip], in: repo)) == nil)

    let ref = try #require(branchCopy.refs.first)
    try await store.restore(ref, as: ref.restoreAs, in: repo)
    #expect(try await Git.run(["rev-parse", "feature"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines) == tip)

    try await store.restore(try #require(stashCopy.refs.first), as: "", in: repo)
    #expect(try await Git.run(["stash", "list"], in: repo).contains("my stash"))
}

@Test func recoveryKeepsAWorktreeThatIsRemoved() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    let parent = try tempDir("wt")
    let worktree = parent.appendingPathComponent("linked")
    defer {
        try? FileManager.default.removeItem(at: repo)
        try? FileManager.default.removeItem(at: parent)
        try? FileManager.default.removeItem(at: store.root)
    }

    _ = try await Git.run(["worktree", "add", "-q", "-b", "side", worktree.path], in: repo)
    try write("a.txt", "worktree edit\n", in: worktree)
    try write("wip.txt", "untracked in worktree\n", in: worktree)

    let plan = try #require(RecoveryPlan.parse(Worktrees.removeArgs(path: worktree.path, force: true)))
    let saved = try #require(try await store.capture(plan, in: repo))
    // Foundation drops `/private` when it resolves `/var`; git does not.
    #expect(saved.worktree.hasSuffix(worktree.path.replacingOccurrences(of: "/private", with: "")))
    _ = try await Git.run(Worktrees.removeArgs(path: worktree.path, force: true), in: repo)

    // One store per repository: the main worktree sees the copy of the removed one.
    let listed = await store.snapshots(forRepoAt: repo)
    #expect(listed.map(\.id) == [saved.id])
    let files = await store.files(of: saved, forRepoAt: repo)
    #expect(Set(files.map(\.path)) == ["a.txt", "wip.txt"])

    try await store.restore(["wip.txt"], from: saved, into: repo)
    #expect(read("wip.txt", in: repo) == "untracked in worktree\n")
}

@Test func recoveryDeletesOldCopies() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: store.root) }

    try write("a.txt", "old\n", in: repo)
    let old = Date().addingTimeInterval(-10 * 86_400)
    _ = try await store.capture(RecoveryPlan(title: "Old", files: .all), in: repo, date: old)
    try write("a.txt", "new\n", in: repo)
    _ = try await store.capture(RecoveryPlan(title: "New", files: .all), in: repo)

    await store.prune()
    #expect(await store.snapshots(forRepoAt: repo).map(\.title) == ["New"])

    try await store.deleteAll(forRepoAt: repo)
    #expect(await store.snapshots(forRepoAt: repo).isEmpty)
    #expect(await store.diskUsage(forRepoAt: repo) == 0)
}

@Test func recoveryWithSnapshotSavesOnceAndHidesItsCommands() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: store.root) }

    try write("a.txt", "dirty\n", in: repo)
    let before = CommandLog.shared.entries().last?.id ?? -1
    try await store.withSnapshot(RecoveryPlan(title: "Discard All Changes", files: .all), in: repo) {
        #expect(RecoveryStore.isCovered)
        _ = try await Git.run(["reset", "--hard", "-q"], in: repo)
    }
    #expect(await store.snapshots(forRepoAt: repo).count == 1)
    let mine = CommandLog.shared.entries().filter { $0.id > before && $0.args.contains("write-tree") }
    #expect(!mine.isEmpty && mine.allSatisfy(\.isRecovery))
}

@Test func prepareWritesFilesAheadWithoutSavingACopy() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    try write("new.txt", "fresh\n", in: repo)
    try write("a.txt", "changed\n", in: repo)
    store.prepare(in: repo)
    // A copy with nothing to save still waits for the store's queue, so `prepare` is done after it.
    _ = try await store.capture(RecoveryPlan(title: "wait"), in: repo)

    #expect(await store.snapshots(forRepoAt: repo).isEmpty)
    let storeDir = store.storeURL(for: repo.appendingPathComponent(".git").resolvingSymlinksInPath())
    for path in ["new.txt", "a.txt"] {
        let sha = try await Git.run(["hash-object", path], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let found = try await Git.runCapture(["cat-file", "-e", sha], in: repo, extraEnv: ["GIT_DIR": storeDir.path, "GIT_ALTERNATE_OBJECT_DIRECTORIES": ""])
        #expect(found.exitCode == 0, "\(path) not in the store")
    }
}

@Test func prepareSkipsChangesOverItsLimit() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    store.settings.maxPrepareSize = 100
    try write("new.txt", String(repeating: "a", count: 60), in: repo)
    try write("other.txt", String(repeating: "b", count: 60), in: repo)
    store.prepare(in: repo)
    _ = try await store.capture(RecoveryPlan(title: "wait"), in: repo)

    let storeDir = store.storeURL(for: repo.appendingPathComponent(".git").resolvingSymlinksInPath())
    let sha = try await Git.run(["hash-object", "new.txt"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    let found = try await Git.runCapture(["cat-file", "-e", sha], in: repo, extraEnv: ["GIT_DIR": storeDir.path, "GIT_ALTERNATE_OBJECT_DIRECTORIES": ""])
    #expect(found.exitCode != 0)
    // The limit is for writing ahead only: a real copy still saves both.
    let copy = try #require(try await store.capture(RecoveryPlan(title: "copy", files: .all), in: repo))
    #expect(await store.files(of: copy, forRepoAt: repo).count == 2)
}

@Test func pruneDeletesAStoreWithoutCopies() async throws {
    let repo = try await makeRepo()
    let store = try makeStore()
    try write("new.txt", "fresh\n", in: repo)
    store.prepare(in: repo)
    _ = try await store.capture(RecoveryPlan(title: "wait"), in: repo)
    let storeDir = store.storeURL(for: repo.appendingPathComponent(".git").resolvingSymlinksInPath())
    #expect(FileManager.default.fileExists(atPath: storeDir.path))

    await store.prune()
    #expect(FileManager.default.fileExists(atPath: storeDir.path), "written a moment ago")

    // git lists no copy when the only ref is damaged, as after a full disk.
    let later = Date().addingTimeInterval(2 * 3600)
    let ref = storeDir.appendingPathComponent("refs/snapshots/damaged")
    try FileManager.default.createDirectory(at: ref.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: ref)
    await store.prune(now: later)
    #expect(FileManager.default.fileExists(atPath: storeDir.path), "a damaged ref may still be saved")

    try FileManager.default.removeItem(at: ref)
    await store.prune(now: later)
    #expect(!FileManager.default.fileExists(atPath: storeDir.path))
}
