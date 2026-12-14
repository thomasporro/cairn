import Foundation
import Testing
@testable import GitCore

@Test func pushArgsMatchCSharp() {
    #expect(PushCommand.args(localBranch: "main", remote: "origin", remoteBranch: "main") == [
        "push", "--progress", "--verbose", "origin", "refs/heads/main:refs/heads/main",
    ])
    #expect(PushCommand.args(
        localBranch: "feat/x",
        remote: "origin",
        remoteBranch: "feat/x",
        withTags: true,
        checkSubmodules: true,
        setUpstream: true,
        forceWithLease: true,
        noVerify: true
    ) == [
        "push", "--progress", "--verbose",
        "--tags", "--recurse-submodules=check", "-u", "--force-with-lease", "--no-verify",
        "origin", "refs/heads/feat/x:refs/heads/feat/x",
    ])
}

@Test func branchWithoutUpstreamPrefillsOriginSameName() {
    let remotes = [
        Remote(name: "upstream", url: "https://example.com/up.git"),
        Remote(name: "origin", url: "https://example.com/origin.git"),
    ]
    let localNoUpstream = Branch(ref: "refs/heads/feat/login", name: "feat/login", isRemote: false, isCurrent: true)
    let target = PushCommand.defaultTarget(for: localNoUpstream, remotes: remotes)
    #expect(target.remote == "origin")
    #expect(target.remoteBranch == "feat/login")
    #expect(target.setUpstream == true)

    let localWithUpstream = Branch(
        ref: "refs/heads/main",
        name: "main",
        isRemote: false,
        isCurrent: true,
        upstream: "refs/remotes/upstream/develop"
    )
    let tracked = PushCommand.defaultTarget(for: localWithUpstream, remotes: remotes)
    #expect(tracked.remote == "upstream")
    #expect(tracked.remoteBranch == "develop")
    #expect(tracked.setUpstream == false)
}

@Test func detectsNonFastForwardRejection() {
    #expect(PushCommand.isNonFastForwardRejection("! [rejected] main -> main (non-fast-forward)"))
    #expect(PushCommand.isNonFastForwardRejection("error: failed to push some refs\nhint: Updates were rejected because the remote contains work"))
    #expect(!PushCommand.isNonFastForwardRejection("fatal: repository not found"))
}

@Test func pushSetsUpstreamAndClearsAheadCount() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-push-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let bare = root.appendingPathComponent("remote.git", isDirectory: true)
    let local = root.appendingPathComponent("local", isDirectory: true)
    try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)

    _ = try await Git.run(["init", "--bare"], in: bare)
    _ = try await Git.run(["clone", bare.path, local.path], in: root)
    _ = try await Git.run(["config", "user.name", "Test"], in: local)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: local)

    try Data("v1\n".utf8).write(to: local.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: local)
    _ = try await Git.run(["commit", "-m", "initial"], in: local)
    _ = try await Git.run(["checkout", "-b", "feat/test"], in: local)

    let before = Branches.parse(try await Git.run(Branches.args, in: local)).first(where: \.isCurrent)!
    #expect(before.name == "feat/test")
    #expect(before.upstream.isEmpty)

    try await PushCommand.push(
        localBranch: before.name,
        remote: "origin",
        remoteBranch: before.name,
        setUpstream: true,
        in: local
    )

    let after = Branches.parse(try await Git.run(Branches.args, in: local)).first(where: \.isCurrent)!
    #expect(after.upstream == "refs/remotes/origin/feat/test")
    #expect(after.ahead == 0)
}
