import Foundation
import Testing
@testable import GitCore

// S-094: the git commands behind the new context-menu items, and their names.

@Test func contextMenuParityArgsMatchCSharp() {
    #expect(FetchCommand.intoArgs(remote: "origin", remoteBranch: "main", localBranch: "main")
        == ["fetch", "--progress", "--verbose", "origin", "main:main"])
    #expect(PushCommand.revisionArgs(sha: "abc", remote: "origin", remoteBranch: "dev")
        == ["push", "--progress", "--verbose", "origin", "abc:refs/heads/dev"])
    #expect(BranchCommand.createArgs(name: "main", basedOn: "origin/main", force: true).contains("-f"))
    #expect(Worktrees.addArgs(path: "/tmp/wt", newBranch: "dev", tracking: "origin/dev")
        == ["worktree", "add", "--track", "-b", "dev", "/tmp/wt", "origin/dev"])
    #expect(Worktrees.addArgs(path: "/tmp/wt", newBranch: "dev") == ["worktree", "add", "-b", "dev", "/tmp/wt"])
    #expect(PatchArchiveCommand.revisionDiffArgs(paths: ["a", "b"], start: "s", end: "")
        == ["diff", "--no-color", "--no-ext-diff", "--binary", "-M", "s", "--", "a", "b"])
}

private func git(_ args: [String], _ dir: URL) async throws -> String {
    try await Git.run(args, in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
}

private func commit(_ name: String, in dir: URL) async throws -> String {
    try "\(name)\n".write(to: dir.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    _ = try await git(["add", "-A"], dir)
    _ = try await git(["commit", "-m", name], dir)
    return try await git(["rev-parse", "HEAD"], dir)
}

@Test func fetchIntoAndPushRevisionMoveOnlyTheirBranch() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-s094-\(UUID().uuidString)")
    let remote = root.appendingPathComponent("remote.git")
    let a = root.appendingPathComponent("a")
    let b = root.appendingPathComponent("b")
    for dir in [remote, a] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(at: root) }

    _ = try await git(["init", "--bare", "-b", "main"], remote)
    _ = try await git(["init", "-b", "main"], a)
    for dir in [a] {
        _ = try await git(["config", "user.name", "Test"], dir)
        _ = try await git(["config", "user.email", "t@example.com"], dir)
    }
    _ = try await commit("one", in: a)
    _ = try await git(["remote", "add", "origin", remote.path], a)
    _ = try await git(["push", "-u", "origin", "main"], a)
    _ = try await git(["clone", remote.path, b.path], root)
    _ = try await git(["config", "user.name", "Test"], b)
    _ = try await git(["config", "user.email", "t@example.com"], b)

    // b works on another branch while main moves on the remote.
    _ = try await git(["switch", "-c", "work"], b)
    let two = try await commit("two", in: a)
    _ = try await git(["push"], a)
    try await FetchCommand.fetchInto(remote: "origin", remoteBranch: "main", localBranch: "main", in: b)
    #expect(try await git(["rev-parse", "main"], b) == two)
    #expect(try await git(["branch", "--show-current"], b) == "work")

    // Push up to Here: the older of two new commits reaches the remote, the newer stays local.
    _ = try await git(["switch", "main"], b)
    let three = try await commit("three", in: b)
    _ = try await commit("four", in: b)
    try await PushCommand.pushRevision(sha: three, remote: "origin", remoteBranch: "main", in: b)
    #expect(try await git(["rev-parse", "main"], remote) == three)
}

@Test func quickRebasePresetSetsOneCommitsStep() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-s094-ir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await git(["init", "-b", "main"], repo)
    _ = try await git(["config", "user.name", "Test"], repo)
    _ = try await git(["config", "user.email", "t@example.com"], repo)
    let base = try await commit("base", in: repo)
    _ = try await commit("one", in: repo)
    let two = try await commit("two", in: repo)

    var items = try await InteractiveRebaseCommand.loadCommits(onto: base, autosquash: false, in: repo)
    InteractiveRebaseCommand.apply([two: .fixup], in: &items)
    #expect(items.map(\.action) == [.fixup, .pick])

    // The oldest commit in the list has nothing to join, so Squash falls back to Pick.
    var oldest = try await InteractiveRebaseCommand.loadCommits(onto: base, autosquash: false, in: repo)
    InteractiveRebaseCommand.apply([oldest[1].id: .squash], in: &oldest)
    #expect(oldest[1].action == .pick)
}

/// One name per action in menus (docs/GLOSSARY.md): New Branch…, Show in Finder, Copy Name.
@Test func menusUseGlossaryNames() throws {
    let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/CairnMac")
    let banned = ["\"Create Branch…\"", "\"Reveal in Finder\"", "\"Copy Branch Name\"", "\"Create Tag…\""]
    var offenders: [String] = []
    for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        for name in banned where text.contains("Button(\(name)") {
            offenders.append("\(file.lastPathComponent): \(name)")
        }
    }
    #expect(offenders.isEmpty, "\(offenders)")
}

// MARK: - What the remaining menu items run, against real repositories

private func scratchRepo(_ tag: String) async throws -> URL {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-s094-\(tag)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    _ = try await git(["init", "-b", "main"], repo)
    _ = try await git(["config", "user.name", "Test"], repo)
    _ = try await git(["config", "user.email", "t@example.com"], repo)
    return repo
}

private func write(_ text: String, _ name: String, in dir: URL) throws {
    try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
}

private func read(_ name: String, in dir: URL) throws -> String {
    try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
}

/// Fast-Forward to <upstream>: `branch -f <local> <upstream>` moves a branch that is not checked out,
/// and git refuses it for the checked-out one (the menu hides it there).
@Test func fastForwardMovesOnlyABranchThatIsNotCheckedOut() async throws {
    let repo = try await scratchRepo("ff")
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await commit("one", in: repo)
    _ = try await git(["branch", "old"], repo)
    let two = try await commit("two", in: repo)

    _ = try await Git.run(BranchCommand.createArgs(name: "old", basedOn: "main", force: true), in: repo)
    #expect(try await git(["rev-parse", "old"], repo) == two)
    #expect(try await git(["branch", "--show-current"], repo) == "main")

    _ = try await git(["switch", "old"], repo)
    await #expect(throws: (any Error).self) {
        try await Git.run(BranchCommand.createArgs(name: "old", basedOn: "main~1", force: true), in: repo)
    }
}

/// Copy as Patch: one line of a commit's diff, and one line of a local change, apply with `git apply --check`.
@Test func copyAsPatchOfOneLineApplies() async throws {
    let repo = try await scratchRepo("copy-patch")
    defer { try? FileManager.default.removeItem(at: repo) }
    let base = (1...20).map { "line \($0)" }
    try write(base.joined(separator: "\n") + "\n", "f.txt", in: repo)
    _ = try await git(["add", "-A"], repo)
    _ = try await git(["commit", "-m", "base"], repo)
    var edited = base
    edited[1] = "line 2 edited"
    edited.insert("new A", at: 5)
    edited[18] = "line 18 edited"
    try write(edited.joined(separator: "\n") + "\n", "f.txt", in: repo)
    _ = try await git(["commit", "-am", "edit"], repo)
    let sha = try await git(["rev-parse", "HEAD"], repo)

    let commitDiff = try #require(await TextDiffCommand.load(
        for: .revisions(base: "\(sha)^", target: sha, file: FileChange(status: "M", path: "f.txt")), in: repo).textDiff)
    let added = try #require(commitDiff.lines.firstIndex { $0.type == .added && $0.content == "new A" })
    let deleted = try #require(commitDiff.lines.firstIndex { $0.type == .deleted && $0.content == "line 18" })
    let patchFile = repo.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).patch")
    defer { try? FileManager.default.removeItem(at: patchFile) }
    for selection in [Set([added]), Set([deleted]), Set([added, deleted])] {
        let patch = try #require(PatchGenerator.generate(path: "f.txt", diff: commitDiff, selectedLineIndices: selection, revert: false))
        try patch.write(to: patchFile)
        _ = try await git(["switch", "--detach", "\(sha)^"], repo)
        _ = try await git(["apply", "--check", patchFile.path], repo)
        _ = try await git(["switch", "main"], repo)
    }

    // A local change: the patch goes onto the index, the old side of an unstaged diff.
    edited[10] = "line 10 local"
    try write(edited.joined(separator: "\n") + "\n", "f.txt", in: repo)
    let local = try #require(await TextDiffCommand.load(
        for: .local(LocalChange(index: .none, workTree: .modified, path: "f.txt"), isStaged: false), in: repo).textDiff)
    let line = try #require(local.lines.firstIndex { $0.type == .added && $0.content == "line 10 local" })
    let patch = try #require(PatchGenerator.generate(path: "f.txt", diff: local, selectedLineIndices: [line], revert: false))
    try patch.write(to: patchFile)
    _ = try await git(["apply", "--check", "--cached", patchFile.path], repo)
}

/// Commit detail and Compare: Save as Patch… of the root commit (from the empty tree) and of a later one,
/// and Restore from Parent Revision brings back the file before the commit.
@Test func revisionPatchAndRestoreFromParent() async throws {
    let repo = try await scratchRepo("rev-patch")
    defer { try? FileManager.default.removeItem(at: repo) }
    let root = try await commit("first", in: repo)
    try write("first\nmore\n", "first.txt", in: repo)
    _ = try await commit("second", in: repo)
    let sha = try await git(["rev-parse", "HEAD"], repo)

    let patchFile = repo.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).patch")
    defer { try? FileManager.default.removeItem(at: patchFile) }
    // Root commit: no parent, so the start is the empty tree.
    try await PatchArchiveCommand.saveRevisionDiffAsPatch(
        paths: ["first.txt"], start: TextDiffCommand.emptyTree(for: root), end: root, saveTo: patchFile, in: repo)
    let rootPatch = try String(contentsOf: patchFile, encoding: .utf8)
    #expect(rootPatch.contains("new file mode") && rootPatch.contains("+first"))

    try await PatchArchiveCommand.saveRevisionDiffAsPatch(
        paths: ["first.txt", "second.txt"], start: "\(sha)^", end: sha, saveTo: patchFile, in: repo)
    let text = try String(contentsOf: patchFile, encoding: .utf8)
    #expect(text.contains("+more") && text.contains("second.txt"))
    _ = try await git(["switch", "--detach", "\(sha)^"], repo)
    _ = try await git(["apply", "--check", patchFile.path], repo)
    _ = try await git(["switch", "main"], repo)

    try await CheckoutCommand.checkoutFile("first.txt", at: "\(sha)^", in: repo)
    #expect(try read("first.txt", in: repo) == "first\n")
}

/// Stashes: Restore This File… takes a tracked file from the stash and an untracked one from `stash^3`;
/// Save as Patch… (`stash^..stash`) holds the tracked change.
@Test func stashRestoreFileAndPatch() async throws {
    let repo = try await scratchRepo("stash")
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await commit("tracked", in: repo)
    try write("stashed\n", "tracked.txt", in: repo)
    try write("new\n", "untracked.txt", in: repo)
    _ = try await git(["stash", "push", "-u"], repo)
    let stash = try #require(try await StashList.load(in: repo).first)
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("untracked.txt").path))

    try await CheckoutCommand.checkoutFile("tracked.txt", at: stash.sha, in: repo)
    try await CheckoutCommand.checkoutFile("untracked.txt", at: "\(stash.sha)^3", in: repo)
    #expect(try read("tracked.txt", in: repo) == "stashed\n")
    #expect(try read("untracked.txt", in: repo) == "new\n")
    #expect(try await StashList.load(in: repo).count == 1)

    let patchFile = repo.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).patch")
    defer { try? FileManager.default.removeItem(at: patchFile) }
    try await PatchArchiveCommand.saveRevisionDiffAsPatch(
        paths: [], start: "\(stash.sha)^", end: stash.sha, saveTo: patchFile, in: repo)
    #expect(try String(contentsOf: patchFile, encoding: .utf8).contains("+stashed"))
}

/// Submodules: Set URL…, Set Branch… (and back to none), Deinit… keeps the `.gitmodules` entry.
@Test func submoduleSetURLBranchAndDeinit() async throws {
    let sub = try await scratchRepo("sub")
    let repo = try await scratchRepo("super")
    defer { for d in [sub, repo] { try? FileManager.default.removeItem(at: d) } }
    _ = try await commit("lib", in: sub)
    _ = try await commit("app", in: repo)
    _ = try await git(["-c", "protocol.file.allow=always", "submodule", "add", sub.path, "lib"], repo)
    _ = try await git(["commit", "-m", "add lib"], repo)

    _ = try await Git.run(Submodules.setURLArgs(path: "lib", url: "https://example.com/lib.git"), in: repo)
    _ = try await Git.run(Submodules.setBranchArgs(path: "lib", branch: "dev"), in: repo)
    var modules = await Submodules.load(in: repo)
    #expect(modules.first?.url == "https://example.com/lib.git")
    #expect(modules.first?.branch == "dev")
    _ = try await Git.run(Submodules.setBranchArgs(path: "lib", branch: ""), in: repo)
    #expect(await Submodules.load(in: repo).first?.branch == "")

    _ = try await Git.run(Submodules.deinitArgs(path: "lib"), in: repo)
    modules = await Submodules.load(in: repo)
    #expect(modules.map(\.path) == ["lib"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: repo.appendingPathComponent("lib").path).isEmpty)
}
