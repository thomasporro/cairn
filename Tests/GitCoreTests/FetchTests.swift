import Foundation
import Testing
@testable import GitCore

@Test func fetchArgsMatchCSharp() {
    #expect(FetchCommand.args(remote: "origin") == [
        "fetch", "--progress", "--verbose", "--tags", "origin",
    ])
    #expect(FetchCommand.args(remote: "upstream", prune: true, noTags: true, force: true) == [
        "fetch", "--progress", "--verbose", "--no-tags", "--prune", "--force", "upstream",
    ])
}

@Test func fetchAllGoesOnAfterARemoteThatFails() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("fetch-all-\(UUID().uuidString)")
    let origin = root.appendingPathComponent("origin"), repo = root.appendingPathComponent("repo")
    for url in [origin, repo] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try await Git.run(["init", "-q", "-b", "main"], in: origin)
    _ = try await Git.run(
        ["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "c"], in: origin
    )
    _ = try await Git.run(["init", "-q"], in: repo)
    let remotes = [Remote(name: "broken", url: root.path + "/missing"), Remote(name: "works", url: origin.path)]
    for remote in remotes { _ = try await Git.run(RemoteCommand.addArgs(name: remote.name, url: remote.url), in: repo) }

    await #expect(throws: GitError.self) { try await FetchCommand.fetchAll(remotes, in: repo) }
    _ = try await Git.run(["rev-parse", "--verify", "refs/remotes/works/main"], in: repo)
}

@Test func parsesBranchesWithTrackStatusAndRemotes() {
    let branchOut = """
    refs/heads/main\0*\0refs/remotes/origin/main\0[ahead 2, behind 1]
    refs/heads/feature\0 \0refs/remotes/origin/feature\0[gone]
    refs/remotes/origin/HEAD\0 \0\0
    refs/remotes/origin/main\0 \0\0
    """
    let branches = Branches.parse(branchOut)
    #expect(branches.count == 3)
    #expect(branches[0].name == "main")
    #expect(branches[0].isCurrent == true)
    #expect(branches[0].ahead == 2)
    #expect(branches[0].behind == 1)
    #expect(branches[0].upstreamRemoteAndBranch?.remote == "origin")
    #expect(branches[0].upstreamRemoteAndBranch?.branch == "main")
    #expect(branches[1].isUpstreamGone == true)
    #expect(branches[2].isRemote == true)
    #expect(branches[2].name == "origin/main")

    let remoteOut = """
    origin\thttps://example.com/repo.git (fetch)
    origin\thttps://example.com/repo.git (push)
    upstream\tgit@example.com:up/repo.git (fetch)
    upstream\tgit@example.com:up/repo-push.git (push)
    """
    let remotes = Remotes.parse(remoteOut)
    #expect(remotes.map(\.name) == ["origin", "upstream"])
    #expect(remotes[0].pushURL == nil)
    #expect(remotes[1].pushURL == "git@example.com:up/repo-push.git")
}

@Test func fetchUpdatesAheadBehindCounts() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-fetch-\(UUID().uuidString)", isDirectory: true)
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
    _ = try await Git.run(["add", "a.txt"], in: cloneA)
    _ = try await Git.run(["commit", "-m", "initial"], in: cloneA)
    _ = try await Git.run(["push", "-u", "origin", "HEAD"], in: cloneA)

    // Clone B pushes a new commit
    _ = try await Git.run(["clone", bare.path, cloneB.path], in: root)
    _ = try await Git.run(["config", "user.name", "Test"], in: cloneB)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: cloneB)
    try Data("v2\n".utf8).write(to: cloneB.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: cloneB)
    _ = try await Git.run(["commit", "-m", "remote change"], in: cloneB)
    _ = try await Git.run(["push"], in: cloneB)

    // Before fetch, cloneA is behind by 0
    let beforeBranches = Branches.parse(try await Git.run(Branches.args, in: cloneA))
    let beforeCurrent = beforeBranches.first(where: \.isCurrent)
    #expect(beforeCurrent?.behind == 0)

    // Fetch on cloneA
    try await FetchCommand.fetch(remote: "origin", in: cloneA)

    let afterBranches = Branches.parse(try await Git.run(Branches.args, in: cloneA))
    let afterCurrent = afterBranches.first(where: \.isCurrent)
    #expect(afterCurrent?.behind == 1)
}

@Test func backgroundGitNeverRunsTheAskpassHelper() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("askpass-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let marker = dir.appendingPathComponent("asked")
    let helper = dir.appendingPathComponent("askpass.sh")
    try Data("#!/bin/sh\ntouch '\(marker.path)'\necho secret\n".utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

    func fill(_ env: [String: String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-c", "credential.helper=", "-c", "core.askPass=\(helper.path)", "credential", "fill"]
        process.currentDirectoryURL = dir
        process.environment = env
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data("protocol=https\nhost=example.invalid\n\n".utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
    }

    let normal = Git.environment(askpassPath: helper.path)
    try fill(normal.merging(Git.noPrompts) { $1 })
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    try fill(normal)
    #expect(FileManager.default.fileExists(atPath: marker.path))
}

@Test func remoteHeadsFollowTheRefspecs() {
    let all = ["+refs/heads/*:refs/remotes/origin/*", "^refs/heads/wip/*"]
    #expect(RemoteHeads.parse("aaa\trefs/heads/main\nbbb\trefs/heads/feature/x\nccc\trefs/heads/wip/y\n", refspecs: all)
        == ["refs/remotes/origin/main": "aaa", "refs/remotes/origin/feature/x": "bbb"])
    let single = ["+refs/heads/main:refs/remotes/origin/main"]
    #expect(RemoteHeads.parse("aaa\trefs/heads/main\nbbb\trefs/heads/dev\n", refspecs: single) == ["refs/remotes/origin/main": "aaa"])
    #expect(RemoteHeads.trackingRef(for: "refs/heads/main", refspecs: ["+refs/heads/*:refs/heads/*"]) == nil)
}

@Test func remoteHeadsSeeNewCommitsWithoutFetchingThem() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("heads-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let commit = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "x"]
    let remote = root.appendingPathComponent("remote"), clone = root.appendingPathComponent("clone")
    _ = try await Git.run(["init", "-b", "main", remote.path], in: root)
    _ = try await Git.run(commit, in: remote)
    _ = try await Git.run(["clone", remote.path, clone.path], in: root)
    let ref = "refs/remotes/origin/main"
    func local() async throws -> String {
        try await Git.run(["rev-parse", ref], in: clone).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let before = try await local()
    #expect(try await RemoteHeads.load(remote: "origin", in: clone) == [ref: before])
    _ = try await Git.run(commit, in: remote)
    let heads = try await RemoteHeads.load(remote: "origin", in: clone)
    #expect(heads[ref] != before)
    #expect(try await local() == before)
    let known = try await Git.runCapture(["cat-file", "-e", heads[ref] ?? ""], in: clone)
    #expect(known.exitCode != 0)
}

@Test func backgroundFetchCanBeTurnedOffForOneRemote() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("skip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                           "commit", "--allow-empty", "-m", "x"], in: repo)
    for name in ["origin", "Up.stream"] { _ = try await Git.run(["remote", "add", name, "/nowhere/\(name)"], in: repo) }
    func skipped() async throws -> [String] {
        try await RepositorySnapshot.load(in: repo).remotes.filter(\.skipsBackgroundFetch).map(\.name)
    }
    #expect(try await skipped() == [])
    try await RemoteCommand.setSkipsBackgroundFetch(true, for: "Up.stream", in: repo)
    #expect(try await skipped() == ["Up.stream"])
    try await RemoteCommand.setSkipsBackgroundFetch(false, for: "Up.stream", in: repo)
    #expect(try await skipped() == [])
}
