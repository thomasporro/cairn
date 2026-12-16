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
        .appendingPathComponent("cairn-push-\(UUID().uuidString)", isDirectory: true)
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

/// A bare remote with one commit on `main`, and two clones of it.
private func forcePushRepos(_ body: (_ mine: URL, _ theirs: URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-force-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try await Git.run(["init", "--bare", "-b", "main", "remote.git"], in: root)
    for name in ["theirs", "mine"] {
        _ = try await Git.run(["clone", "remote.git", name], in: root)
        let repo = root.appendingPathComponent(name)
        for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")] {
            try await GitConfig.set(key, value, scope: .local, in: repo)
        }
        if name == "theirs" {
            _ = try await Git.run(["commit", "--allow-empty", "-m", "one"], in: repo)
            _ = try await Git.run(["push", "origin", "HEAD:main"], in: repo)
        }
    }
    try await body(root.appendingPathComponent("mine"), root.appendingPathComponent("theirs"))
}

private func amend(_ message: String, in repo: URL) async throws {
    _ = try await Git.run(["commit", "--amend", "--allow-empty", "-m", message], in: repo)
}

private func forcePush(_ local: String = "main", to remoteBranch: String = "main", in repo: URL) async throws {
    try await PushCommand.push(localBranch: local, remote: "origin", remoteBranch: remoteBranch, forceWithLease: true, in: repo)
}

@Test func forcePushAfterABackgroundFetchKeepsTheOtherCommit() async throws {
    try await forcePushRepos { mine, theirs in
        _ = try await Git.run(["commit", "--allow-empty", "-m", "theirs"], in: theirs)
        _ = try await Git.run(["push", "origin", "HEAD:main"], in: theirs)
        try await amend("mine", in: mine)
        _ = try await Git.run(["fetch"], in: mine)

        let error = await #expect(throws: GitError.self) { try await forcePush(in: mine) }
        #expect(PushCommand.isNonFastForwardRejection(error?.message ?? ""))
        #expect(try await Git.run(["ls-remote", "origin", "main"], in: mine).hasPrefix(
            try await Git.run(["rev-parse", "HEAD"], in: theirs).trimmingCharacters(in: .newlines)
        ))

        // Seen and brought in: now it may go.
        _ = try await Git.run(["pull", "--no-rebase", "--no-edit", "--allow-unrelated-histories"], in: mine)
        try await amend("mine again", in: mine)
        try await forcePush(in: mine)
    }
}

@Test func forcePushWorksWithoutARemoteTrackingReflog() async throws {
    try await forcePushRepos { mine, _ in
        // Fresh clone: `origin/main` has no reflog yet.
        try await amend("first", in: mine)
        try await forcePush(in: mine)
        // The push wrote one.
        #expect(await PushCommand.canForceIfIncludes(localBranch: "main", remote: "origin", remoteBranch: "main", in: mine))
        try await amend("second", in: mine)
        try await forcePush(in: mine)

        // Another name on the remote.
        _ = try await Git.run(["checkout", "-b", "fix"], in: mine)
        try await amend("third", in: mine)
        try await forcePush("fix", to: "main", in: mine)

        // Expired entries leave an empty reflog.
        _ = try await Git.run(["checkout", "-B", "main"], in: mine)
        _ = try await Git.run(["reflog", "expire", "--expire=now", "--all"], in: mine)
        try await amend("fourth", in: mine)
        try await forcePush(in: mine)
    }
    try await forcePushRepos { mine, _ in
        try await GitConfig.set("core.logAllRefUpdates", "false", scope: .local, in: mine)
        try FileManager.default.removeItem(at: mine.appendingPathComponent(".git/logs"))
        try await amend("no logs", in: mine)
        try await forcePush(in: mine)
    }
}
