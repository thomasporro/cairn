import Foundation
import Testing
@testable import GitCore

@Test func repositorySnapshotLoadsAllSectionsAndRespectsRefAndFilters() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-snapshot-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let origin = root.appendingPathComponent("origin.git")
    let sub = root.appendingPathComponent("sub")
    let repo = root.appendingPathComponent("repo")
    let linkedWorktree = root.appendingPathComponent("wt-feature")
    for dir in [origin, sub, repo] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // Bare remote
    _ = try await Git.run(["init", "--bare"], in: origin)

    // Submodule repo
    try await InitCommand.initialize(at: sub)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--allow-empty", "-m", "sub init"],
        in: sub
    )

    // Main repo with initial commit on main
    try await InitCommand.initialize(at: repo)
    _ = try await Git.run(["checkout", "-b", "main"], in: repo)
    let readme = repo.appendingPathComponent("README.md")
    try "hello\n".write(to: readme, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "README.md"], in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "Initial commit #12"],
        in: repo
    )

    // Remote + push
    _ = try await Git.run(["remote", "add", "origin", origin.path], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repo)

    // Feature branch with its own commit + linked worktree
    _ = try await Git.run(["checkout", "-b", "feature"], in: repo)
    let featureFile = repo.appendingPathComponent("feature.txt")
    try "feature work\n".write(to: featureFile, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "feature.txt"], in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "Feature commit"],
        in: repo
    )
    _ = try await Git.run(["checkout", "main"], in: repo)
    _ = try await Git.run(Worktrees.addArgs(path: linkedWorktree.path, existingBranch: "feature"), in: repo)

    // Submodule
    try await Submodules.add(url: sub.path, path: "vendor/sub", in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "Add submodule"],
        in: repo
    )

    // Annotated tag
    try await TagCommand.create(name: "v1.0.0", basedOn: "HEAD", annotated: true, message: "Release 1.0.0", in: repo)

    // Issue tracker rule
    try await IssueTracker.add(
        IssueTrackerRule(name: "GitHub", regexString: "#(\\d+)", urlTemplate: "https://example.com/issues/$1", isShared: false),
        in: repo
    )

    // Stash
    try "stashed change\n".write(to: readme, atomically: true, encoding: .utf8)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "stash", "push", "-m", "WIP readme"],
        in: repo
    )

    // Local changes (1 modified tracked + 1 untracked)
    try "modified working copy\n".write(to: readme, atomically: true, encoding: .utf8)
    try "new file\n".write(to: repo.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

    // Load full snapshot
    let snapshot = try await RepositorySnapshot.load(in: repo)

    let localBranchNames = Set(snapshot.branches.filter { !$0.isRemote }.map(\.name))
    #expect(localBranchNames.contains("main"))
    #expect(localBranchNames.contains("feature"))
    #expect(snapshot.branches.first(where: { !$0.isRemote && $0.isCurrent })?.name == "main")
    #expect(snapshot.remotes.map(\.name) == ["origin"])
    #expect(snapshot.tags.map(\.name) == ["v1.0.0"])
    #expect(snapshot.stashes.count == 1)
    #expect(snapshot.stashes.first?.message.contains("WIP readme") == true)
    #expect(snapshot.commits.count == 3)
    #expect(snapshot.commits.map(\.subject).contains("Feature commit"))
    #expect(snapshot.commitGraph.dots.count == snapshot.commits.count)
    #expect(Set(snapshot.localChanges.map(\.path)) == Set(["README.md", "notes.txt"]))
    #expect(snapshot.submodules.map(\.path) == ["vendor/sub"])
    #expect(snapshot.worktrees.count == 1)
    #expect(snapshot.worktrees.first?.branchName == "feature")
    #expect(snapshot.issueTrackerRules.map(\.name) == ["GitHub"])
    #expect(snapshot.inProgress == nil)

    // History without `git status`: Local Changes load on their own.
    let historyOnly = try await RepositorySnapshot.load(in: repo, includeLocalChanges: false)
    #expect(historyOnly.localChanges.isEmpty)
    #expect(historyOnly.commits.map(\.id) == snapshot.commits.map(\.id))

    // Ref filter: only commits reachable from main (excludes "Feature commit")
    let mainOnly = try await RepositorySnapshot.load(in: repo, ref: "refs/heads/main")
    #expect(mainOnly.commits.count == 2)
    #expect(!mainOnly.commits.map(\.subject).contains("Feature commit"))

    // HistoryFilter: exclude feature branch
    let filtered = try await RepositorySnapshot.load(
        in: repo,
        filters: [HistoryFilter(pattern: "refs/heads/feature", type: .localBranch, mode: .excluded)]
    )
    #expect(!filtered.commits.map(\.subject).contains("Feature commit"))
}

@Test func repositorySnapshotDetectsInProgressMergeConflict() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-snapshot-conflict-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: repo) }
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)

    try await InitCommand.initialize(at: repo)
    _ = try await Git.run(["checkout", "-b", "main"], in: repo)
    let file = repo.appendingPathComponent("shared.txt")
    try "base\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "shared.txt"], in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "base"],
        in: repo
    )

    _ = try await Git.run(["checkout", "-b", "side"], in: repo)
    try "side\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "shared.txt"], in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "side"],
        in: repo
    )

    _ = try await Git.run(["checkout", "main"], in: repo)
    try "main\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "shared.txt"], in: repo)
    _ = try await Git.run(
        ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "main"],
        in: repo
    )

    // Trigger merge conflict (expected non-zero exit)
    _ = try? await Git.run(["merge", "side"], in: repo)

    let snapshot = try await RepositorySnapshot.load(in: repo)
    #expect(snapshot.inProgress?.operation == .merge)
    #expect(snapshot.localChanges.contains(where: { $0.path == "shared.txt" && $0.isConflicted }))
}

/// A filter saved for a branch that is gone, or a repository without commits, must still open.
@Test func snapshotLoadsWithStaleFilterAndUnbornHead() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    #expect(try await RepositorySnapshot.load(in: repo, ref: nil, filters: [], limit: 10).commits.isEmpty)
    for args in [["config", "user.name", "T"], ["config", "user.email", "t@example.com"], ["commit", "-q", "--allow-empty", "-m", "c"]] {
        _ = try await Git.run(args, in: repo)
    }
    let gone = HistoryFilter(pattern: "refs/heads/gone", type: .localBranch, mode: .included)
    _ = try await RepositorySnapshot.load(in: repo, ref: nil, filters: [gone], limit: 10)
}
