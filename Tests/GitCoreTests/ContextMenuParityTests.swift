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
