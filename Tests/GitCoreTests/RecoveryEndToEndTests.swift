import Foundation
import Testing
@testable import GitCore

// Each test runs Cairn's own commands with Recover Lost Work switched on, through the same hook in
// `Git.runCapture` the app uses. `RecoveryStore.$override` gives every test its own store.

private func tempDir(_ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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

private func git(_ args: [String], in dir: URL) async throws -> String {
    try await Git.run(args, in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
}

private func makeRepo() async throws -> URL {
    let dir = try tempDir("e2e")
    _ = try await git(["init", "-q", "-b", "main"], in: dir)
    _ = try await git(["config", "user.name", "Test"], in: dir)
    _ = try await git(["config", "user.email", "test@example.com"], in: dir)
    try write("a.txt", "one\n", in: dir)
    try write(".gitignore", "*.log\n", in: dir)
    _ = try await git(["add", "."], in: dir)
    _ = try await git(["commit", "-q", "-m", "init"], in: dir)
    return dir
}

/// Runs `body` with a fresh, switched-on store for every git command it makes.
private func withRecovery(
    timeout: Duration = .seconds(120),
    onFailure: (@Sendable (String, String) async -> Bool)? = nil,
    root: URL? = nil,
    _ body: (RecoveryStore) async throws -> Void
) async throws {
    var settings = RecoveryStore.Settings()
    settings.isEnabled = true
    settings.timeout = timeout
    let store = RecoveryStore(root: try root ?? tempDir("e2e-store"), settings: settings)
    store.onFailure = onFailure
    defer { try? FileManager.default.removeItem(at: store.root) }
    try await RecoveryStore.$override.withValue(store) { try await body(store) }
}

/// The newest copy, its files, and every file put back where it came from.
@discardableResult
private func undoNewest(_ store: RecoveryStore, in repo: URL) async throws -> RecoverySnapshot {
    let copy = try #require(await store.snapshots(forRepoAt: repo).first)
    let files = await store.files(of: copy, forRepoAt: repo)
    try await store.restore(files.map(\.path), from: copy, into: repo)
    return copy
}

@Test func e2eDiscardSelectedFilesThenUndo() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        try write("a.txt", "edited\n", in: repo)
        try write("new.txt", "brand new\n", in: repo)
        try write("keep.txt", "not selected\n", in: repo)
        let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo)).filter { $0.path != "keep.txt" }
        try await DiscardCommand.discard(changes, in: repo)
        #expect(read("a.txt", in: repo) == "one\n")
        #expect(read("new.txt", in: repo) == nil)

        let copies = await store.snapshots(forRepoAt: repo)
        #expect(copies.count == 1, "one copy, not one per git command inside the discard")
        #expect(copies.first?.title == "Discard Changes")
        let copy = try await undoNewest(store, in: repo)
        #expect(Set(await store.files(of: copy, forRepoAt: repo).map(\.path)) == ["a.txt", "new.txt"])
        #expect(read("a.txt", in: repo) == "edited\n")
        #expect(read("new.txt", in: repo) == "brand new\n")
        #expect(read("keep.txt", in: repo) == "not selected\n")
    }
}

@Test func e2eDiscardAllAndPullWithDiscard() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        try write("a.txt", "edited\n", in: repo)
        try write("debug.log", "ignored\n", in: repo)
        _ = try await git(["add", "a.txt"], in: repo)
        try write("a.txt", "edited twice\n", in: repo)
        try await DiscardCommand.discardAll(in: repo)
        #expect(read("a.txt", in: repo) == "one\n")
        #expect(await store.snapshots(forRepoAt: repo).map(\.title) == ["Discard All Changes"])

        let copy = try await undoNewest(store, in: repo)
        #expect(read("a.txt", in: repo) == "edited twice\n")
        // The staged version is in the copy too.
        let staged = try await store.contents(of: "a.txt", in: copy, staged: true, forRepoAt: repo)
        #expect(String(decoding: staged, as: UTF8.self) == "edited\n")
        // Gitignored files are never in a copy.
        #expect(await store.files(of: copy, forRepoAt: repo).contains { $0.path == "debug.log" } == false)
    }
}

@Test func e2eResetHardSavesFilesAndTheOldHead() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        try write("b.txt", "second\n", in: repo)
        _ = try await git(["add", "b.txt"], in: repo)
        _ = try await git(["commit", "-q", "-m", "second"], in: repo)
        let second = try await git(["rev-parse", "HEAD"], in: repo)
        try write("a.txt", "uncommitted\n", in: repo)

        try await ResetCommand.reset(to: "HEAD~1", mode: .hard, in: repo)
        #expect(read("a.txt", in: repo) == "one\n")

        let copy = try #require(await store.snapshots(forRepoAt: repo).first)
        #expect(copy.title.hasPrefix("Reset --hard"))
        #expect(copy.refs.first?.sha == second)
        #expect(copy.refs.first?.restoreAs == "main-before-reset")
        try await undoNewest(store, in: repo)
        #expect(read("a.txt", in: repo) == "uncommitted\n")
        try await store.restore(try #require(copy.refs.first), as: "main-before-reset", in: repo)
        #expect(try await git(["rev-parse", "main-before-reset"], in: repo) == second)
    }
}

@Test func e2eCleanAndForcedCheckoutAndAbort() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        // clean
        try write("scratch/notes.txt", "untracked\n", in: repo)
        _ = try await Git.run(try #require(DiscardCommand.cleanArgs(includeUntracked: true, includeIgnored: false)), in: repo)
        #expect(read("scratch/notes.txt", in: repo) == nil)
        try await undoNewest(store, in: repo)
        #expect(read("scratch/notes.txt", in: repo) == "untracked\n")

        // checkout, discarding changes
        _ = try await git(["branch", "other"], in: repo)
        try write("a.txt", "local edit\n", in: repo)
        try await CheckoutCommand.checkoutBranch("other", localChangesAction: .discard, in: repo)
        #expect(read("a.txt", in: repo) == "one\n")
        #expect(await store.snapshots(forRepoAt: repo).first?.title == "Switch Branch, Discarding Changes")
        try await undoNewest(store, in: repo)
        #expect(read("a.txt", in: repo) == "local edit\n")
        _ = try await git(["checkout", "-q", "--", "a.txt"], in: repo)

        // abort a conflicted merge
        _ = try await git(["checkout", "-q", "-b", "theirs"], in: repo)
        try write("a.txt", "theirs\n", in: repo)
        _ = try await git(["commit", "-q", "-am", "theirs"], in: repo)
        _ = try await git(["checkout", "-q", "other"], in: repo)
        try write("a.txt", "ours\n", in: repo)
        _ = try await git(["commit", "-q", "-am", "ours"], in: repo)
        _ = try? await Git.run(["merge", "theirs"], in: repo)
        try write("a.txt", "half resolved\n", in: repo)
        _ = try await Git.run(["merge", "--abort"], in: repo)
        #expect(read("a.txt", in: repo) == "ours\n")
        #expect(await store.snapshots(forRepoAt: repo).first?.title == "Abort Merge")
        try await undoNewest(store, in: repo)
        #expect(read("a.txt", in: repo) == "half resolved\n")
    }
}

@Test func e2eDeleteBranchAndDropStashCanBeUndone() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        _ = try await git(["checkout", "-q", "-b", "feature"], in: repo)
        try write("f.txt", "feature\n", in: repo)
        _ = try await git(["add", "f.txt"], in: repo)
        _ = try await git(["commit", "-q", "-m", "feature"], in: repo)
        let tip = try await git(["rev-parse", "HEAD"], in: repo)
        _ = try await git(["checkout", "-q", "main"], in: repo)
        _ = try await Git.run(BranchCommand.deleteLocalArgs(name: "feature", force: true), in: repo)

        try write("a.txt", "stashed\n", in: repo)
        try await StashCommand.push(message: "wip", includeUntracked: false, onlyStaged: false, afterMode: .discard, in: repo)
        try await StashCommand.drop(name: "stash@{0}", in: repo)
        #expect(try await git(["stash", "list"], in: repo).isEmpty)

        _ = try await git(["reflog", "expire", "--expire=now", "--expire-unreachable=now", "--all"], in: repo)
        _ = try await git(["gc", "--prune=now", "-q"], in: repo)

        let copies = await store.snapshots(forRepoAt: repo)
        #expect(copies.map(\.title) == ["Drop Stash", "Delete Branch feature"])
        try await store.restore(try #require(copies[1].refs.first), as: "feature", in: repo)
        #expect(try await git(["rev-parse", "feature"], in: repo) == tip)
        try await store.restore(try #require(copies[0].refs.first), as: "", in: repo)
        _ = try await git(["stash", "pop", "-q"], in: repo)
        #expect(read("a.txt", in: repo) == "stashed\n")
    }
}

@Test func e2eForcePushKeepsTheOldRemoteCommit() async throws {
    let repo = try await makeRepo()
    let remote = try tempDir("e2e-remote")
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: remote) }
    _ = try await git(["init", "-q", "--bare"], in: remote)
    _ = try await git(["remote", "add", "origin", remote.path], in: repo)
    try write("pushed.txt", "on the remote\n", in: repo)
    _ = try await git(["add", "pushed.txt"], in: repo)
    _ = try await git(["commit", "-q", "-m", "pushed"], in: repo)
    _ = try await git(["push", "-q", "-u", "origin", "main"], in: repo)
    let old = try await git(["rev-parse", "origin/main"], in: repo)

    try await withRecovery { store in
        _ = try await git(["reset", "-q", "--soft", "HEAD~1"], in: repo)
        _ = try await git(["commit", "-q", "-m", "rewritten"], in: repo)
        try await PushCommand.push(localBranch: "main", remote: "origin", remoteBranch: "main", forceWithLease: true, in: repo)
        #expect(try await git(["rev-parse", "origin/main"], in: repo) != old)

        let copy = try #require(await store.snapshots(forRepoAt: repo).first)
        #expect(copy.title == "Force Push origin/main")
        let ref = try #require(copy.refs.first)
        #expect(ref.sha == old)
        try await store.restore(ref, as: ref.restoreAs, in: repo)
        #expect(try await git(["rev-parse", "main-before-push"], in: repo) == old)
    }
}

@Test func e2eRemoveWorktreeFromTheMainWorktree() async throws {
    let repo = try await makeRepo()
    let parent = try tempDir("e2e-wt")
    let worktree = parent.appendingPathComponent("side")
    defer { try? FileManager.default.removeItem(at: repo); try? FileManager.default.removeItem(at: parent) }
    try await withRecovery { store in
        _ = try await git(["worktree", "add", "-q", "-b", "side", worktree.path], in: repo)
        try write("wip.txt", "only in the worktree\n", in: worktree)
        try write("a.txt", "worktree edit\n", in: worktree)
        _ = try await Git.run(Worktrees.removeArgs(path: worktree.path, force: true), in: repo)
        #expect(FileManager.default.fileExists(atPath: worktree.path) == false)

        let copy = try #require(await store.snapshots(forRepoAt: repo).first)
        #expect(copy.title == "Remove Worktree side")
        #expect(copy.branch == "side")
        let files = await store.files(of: copy, forRepoAt: repo)
        #expect(Set(files.map(\.path)) == ["a.txt", "wip.txt"])
        try await store.restore(["wip.txt"], from: copy, into: repo)
        #expect(read("wip.txt", in: repo) == "only in the worktree\n")
    }
}

@Test func e2eCommandsThatLoseNothingSaveNothing() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        try write("a.txt", "edited\n", in: repo)
        _ = try await Git.run(LocalChanges.args(), in: repo)
        try await Staging.stage(LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo)), in: repo)
        _ = try await git(["commit", "-q", "-m", "work"], in: repo)
        _ = try await git(["branch", "topic"], in: repo)
        _ = try await git(["checkout", "-q", "topic"], in: repo)
        _ = try await git(["log", "--oneline"], in: repo)
        #expect(await store.snapshots(forRepoAt: repo).isEmpty)
    }
}

@Test func e2eSwitchedOffSavesNothing() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    try await withRecovery { store in
        store.settings.isEnabled = false
        try write("a.txt", "edited\n", in: repo)
        try await DiscardCommand.discardAll(in: repo)
        #expect(await store.snapshots(forRepoAt: repo).isEmpty)
    }
}

@Test func e2eNoCopyAsksBeforeGoingOn() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    // A store that cannot be created: every copy fails.
    let blocked = try tempDir("e2e-blocked").appendingPathComponent("file")
    try Data().write(to: blocked)
    let asked = AskLog()

    try await withRecovery(onFailure: { title, _ in await asked.add(title); return false }, root: blocked) { _ in
        try write("a.txt", "precious\n", in: repo)
        await #expect(throws: GitError.self) { try await DiscardCommand.discardAll(in: repo) }
        #expect(read("a.txt", in: repo) == "precious\n", "cancelled: nothing was discarded")
    }
    #expect(await asked.titles == ["Discard All Changes"])

    try await withRecovery(onFailure: { _, _ in true }, root: blocked) { _ in
        try await DiscardCommand.discardAll(in: repo)
        #expect(read("a.txt", in: repo) == "one\n", "went on without a copy")
    }
}

@Test func e2eTooSlowCountsAsNoCopy() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    let asked = AskLog()
    try await withRecovery(timeout: .milliseconds(1), onFailure: { _, reason in await asked.add(reason); return false }) { _ in
        try write("a.txt", "precious\n", in: repo)
        await #expect(throws: GitError.self) { try await DiscardCommand.discardAll(in: repo) }
        #expect(read("a.txt", in: repo) == "precious\n")
    }
    #expect(await asked.titles.first?.contains("longer than") == true)
}

private actor AskLog {
    var titles: [String] = []
    func add(_ title: String) { titles.append(title) }
}

/// A repository the size of a real project: the copy before a discard must stay well under the 5 s limit.
@Test func e2eCopyIsFastOnALargeRepository() async throws {
    let repo = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    for dir in 0..<100 {
        for file in 0..<200 {
            try write("src/m\(dir)/f\(file).swift", "// file \(dir)/\(file)\n" + String(repeating: "let x = \(file)\n", count: 20), in: repo)
        }
    }
    _ = try await git(["add", "."], in: repo)
    _ = try await git(["commit", "-q", "-m", "20000 files"], in: repo)
    for i in 0..<200 { try write("src/m\(i % 100)/f\(i).swift", "edited \(i)\n", in: repo) }
    for i in 0..<300 { try write("new/n\(i).txt", String(repeating: "new \(i)\n", count: 50), in: repo) }

    try await withRecovery { store in
        let clock = ContinuousClock()
        let wholeTree = try await clock.measure {
            _ = try await store.capture(RecoveryPlan(title: "Reset", files: .all), in: repo)
        }
        let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
        let selected = Array(changes.prefix(20))
        let twenty = try await clock.measure { try await DiscardCommand.discard(selected, in: repo) }
        let used = await store.diskUsage(forRepoAt: repo)
        print("RECOVERY large repo: whole tree \(wholeTree), 20 files \(twenty), store \(used / 1024) KB")
        // CI's Intel Macs vary from 3.4 to 5.9 s for the same copy.
        let limit = ProcessInfo.processInfo.environment["CI"] == nil ? 5 : 10
        #expect(wholeTree < .seconds(limit))
        #expect(twenty < .seconds(5))
        // Only what is not committed is stored (500 small files), never the 20 000 committed ones.
        #expect(used < 2 * 1024 * 1024)
    }
}
