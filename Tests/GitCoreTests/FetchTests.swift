import Foundation
import Testing
@testable import GitCore

@Test func fetchArgsMatchCSharp() {
    #expect(FetchCommand.args(remote: "origin") == [
        "fetch", "--progress", "--verbose", "--tags", "origin",
    ])
    #expect(FetchCommand.args(remote: "origin", allRemotes: true, prune: true, noTags: true) == [
        "fetch", "--progress", "--verbose", "--no-tags", "--prune", "--all",
    ])
    #expect(FetchCommand.args(remote: "upstream", prune: true, noTags: true, force: true) == [
        "fetch", "--progress", "--verbose", "--no-tags", "--prune", "--force", "upstream",
    ])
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
        .appendingPathComponent("sourcegit-fetch-\(UUID().uuidString)", isDirectory: true)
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
