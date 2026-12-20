import Foundation
import Testing
@testable import GitCore

@Test func historyFilterIncludedArgsMatchCSharp() {
    let filters = [
        HistoryFilter(pattern: "refs/heads/main", type: .localBranch, mode: .included),
        HistoryFilter(pattern: "refs/heads/feature", type: .localBranchFolder, mode: .included),
        HistoryFilter(pattern: "refs/remotes/origin/dev", type: .remoteBranch, mode: .included),
        HistoryFilter(pattern: "refs/remotes/origin", type: .remoteBranchFolder, mode: .included),
        HistoryFilter(pattern: "v1.0", type: .tag, mode: .included),
    ]

    let args = HistoryFilter.buildLogRefArgs(filters: filters)
    #expect(args == [
        "refs/heads/main",
        "--branches=feature/*",
        "refs/remotes/origin/dev",
        "--remotes=origin/*",
        "refs/tags/v1.0",
    ])
}

@Test func historyFilterExcludedArgsMatchCSharp() {
    let filters = [
        HistoryFilter(pattern: "refs/heads/wip", type: .localBranch, mode: .excluded),
        HistoryFilter(pattern: "refs/remotes/origin/old", type: .remoteBranch, mode: .excluded),
        HistoryFilter(pattern: "v0.1", type: .tag, mode: .excluded),
    ]

    let args = HistoryFilter.buildLogRefArgs(filters: filters)
    #expect(args == [
        "--exclude=wip",
        "--decorate-refs-exclude=refs/heads/wip",
        "--branches",
        "--exclude=origin/old",
        "--decorate-refs-exclude=refs/remotes/origin/old",
        "--exclude=origin/HEAD",
        "--remotes",
        "--exclude=v0.1",
        "--decorate-refs-exclude=refs/tags/v0.1",
        "--tags",
    ])
}

@Test func historyFiltersSurviveRestartPerRepo() throws {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("sg-filters-\(UUID().uuidString)")
        .appendingPathComponent("states.json")
    defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

    let filter = HistoryFilter(pattern: "refs/heads/feature", type: .localBranchFolder, mode: .included)
    let store1 = RepoUIStateStore(fileURL: tmp)
    try store1.save(RepoUIState(expandedNodes: ["refs/heads/feature"], historyFilters: [filter]), for: "/tmp/repo-a")

    let store2 = RepoUIStateStore(fileURL: tmp)
    let restored = store2.load(for: "/tmp/repo-a")
    #expect(restored.historyFilters == [filter])
    #expect(store2.load(for: "/tmp/repo-b").historyFilters.isEmpty)
}

private func included(_ pattern: String, _ type: HistoryFilterType = .localBranch) -> HistoryFilter {
    HistoryFilter(pattern: pattern, type: type, mode: .included)
}

@Test func filtersShareOneMode() {
    var filters: [HistoryFilter] = []
    var changed: Bool
    changed = filters.update(pattern: "refs/heads/a", type: .localBranch, mode: .included)
    #expect(changed)
    changed = filters.update(pattern: "refs/heads/a", type: .localBranch, mode: .included)
    #expect(!changed)
    changed = filters.update(pattern: "v1", type: .tag, mode: .included)
    #expect(changed)
    #expect(filters.count == 2)

    changed = filters.update(pattern: "refs/heads/a", type: .localBranch, mode: .excluded)
    #expect(changed)
    #expect(filters == [HistoryFilter(pattern: "refs/heads/a", type: .localBranch, mode: .excluded)])

    changed = filters.update(pattern: "v1", type: .tag, mode: .none)
    #expect(!changed)
    changed = filters.update(pattern: "refs/heads/a", type: .localBranch, mode: .none)
    #expect(changed)
    #expect(filters.isEmpty && filters.mode == .none)
}

@Test func branchFilterFollowsItsUpstreamAndReplacesFolders() {
    var filters = [
        included("refs/heads/feature", .localBranchFolder),
        included("refs/heads/feature/ui", .localBranchFolder),
        included("refs/heads/feature-x", .localBranchFolder),
    ]
    filters.setBranch(
        "refs/heads/feature/ui/tabs", type: .localBranch,
        upstream: "refs/remotes/origin/feature/ui/tabs", mode: .included
    )
    #expect(filters == [
        included("refs/heads/feature-x", .localBranchFolder),
        included("refs/heads/feature/ui/tabs"),
        included("refs/remotes/origin/feature/ui/tabs", .remoteBranch),
    ])
}

@Test func folderFilterReplacesFiltersBelowIt() {
    var filters = [
        included("refs/heads/feature/a"),
        included("refs/heads/feature/ui", .localBranchFolder),
        included("refs/heads/feature-x"),
        included("feature/tag", .tag),
    ]
    filters.setBranch("refs/heads/feature", type: .localBranchFolder, mode: .included)
    #expect(filters == [
        included("refs/heads/feature-x"),
        included("feature/tag", .tag),
        included("refs/heads/feature", .localBranchFolder),
    ])
    #expect(filters.coversWithFolder("refs/heads/feature/a", type: .localBranchFolder))
    #expect(!filters.coversWithFolder("refs/heads/feature-x", type: .localBranchFolder))
    #expect(!filters.coversWithFolder("refs/heads/feature/a", type: .remoteBranchFolder))
}

@Test func renamedBranchKeepsItsFilterOnce() {
    var filters = [included("refs/heads/old"), included("refs/heads/new"), included("old", .tag)]
    filters.renameBranch(from: "refs/heads/old", to: "refs/heads/new")
    #expect(filters == [included("refs/heads/new"), included("old", .tag)])
    filters.renameBranch(from: "refs/heads/unknown", to: "refs/heads/x")
    #expect(filters.count == 2)
}

@Test func checkedOutBranchJoinsIncludedFiltersOnly() {
    let branch = Branch(ref: "refs/heads/feature/a", name: "feature/a", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/feature/a")
    var none: [HistoryFilter] = []
    none.includeCheckedOut(branch)
    #expect(none.isEmpty)

    var excluded = [HistoryFilter(pattern: "refs/heads/feature/a", type: .localBranch, mode: .excluded)]
    excluded.includeCheckedOut(branch)
    #expect(excluded.count == 1 && excluded.mode == .excluded)

    var covered = [included("refs/heads/feature", .localBranchFolder)]
    covered.includeCheckedOut(branch)
    #expect(covered == [included("refs/heads/feature", .localBranchFolder)])

    var main = [included("refs/heads/main")]
    main.includeCheckedOut(branch)
    #expect(main.map(\.pattern) == ["refs/heads/main", "refs/heads/feature/a", "refs/remotes/origin/feature/a"])
}

@Test func filtersAreJudgedAgainstLiveRefs() {
    let refs = LiveRefs(branches: [Branch(ref: "refs/heads/feature/a", name: "feature/a", isRemote: false)], tags: [])
    #expect(refs.isValid(included("refs/heads/feature/a")))
    #expect(!refs.isValid(included("refs/heads/feature")))
    #expect(refs.isValid(included("refs/heads/feature", .localBranchFolder)))
    #expect(!refs.isValid(included("refs/heads/feat", .localBranchFolder)))
    #expect(!refs.isValid(included("refs/remotes/origin", .remoteBranchFolder)))
    #expect(!refs.isValid(included("v1", .tag)))
}

@Test func historyOptionsMapToLogArgs() {
    var options = HistoryOptions()
    #expect(options.logArgs == ["--date-order"])
    options.topologicalOrder = true
    options.showLostCommits = true
    options.firstParentOnly = true
    options.decoratedOnly = true
    #expect(options.logArgs == ["--topo-order", "--reflog", "--first-parent", "--simplify-by-decoration"])

    var focus = HistoryOptions()
    focus.focusOnCurrentBranch = true
    focus.showLostCommits = true
    #expect(focus.logArgs == ["--date-order"])
    focus.firstParentOnly = true
    focus.decoratedOnly = true
    #expect(focus.logArgs == ["--date-order", "--first-parent", "--simplify-by-decoration"])
    let filters = [included("refs/heads/other")]
    #expect(Log.args(ref: nil, filters: filters, options: focus, upstream: "refs/remotes/origin/main").suffix(3)
        == ["HEAD", "refs/remotes/origin/main", "--"])
    #expect(Log.args(ref: nil, filters: filters, options: focus).suffix(3) == ["--ignore-missing", "HEAD", "--"])
}

@Test func stateSavedBeforeHistoryOptionsStillLoads() throws {
    let state = try JSONDecoder().decode(RepoUIState.self, from: Data(#"{"historyFilters":[]}"#.utf8))
    #expect(state.historyOptions == HistoryOptions())
}

@Test func historyOptionsShowTheRightCommits() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID().uuidString)")
    let origin = root.appendingPathComponent("origin"), repo = root.appendingPathComponent("repo")
    try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    func git(_ args: String..., in dir: URL) async throws {
        _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com"] + args, in: dir)
    }
    func commit(_ subject: String, in dir: URL) async throws {
        try await git("commit", "-q", "--allow-empty", "-m", subject, in: dir)
    }
    func subjects(_ change: (inout HistoryOptions) -> Void) async throws -> Set<String> {
        var options = HistoryOptions()
        change(&options)
        return Set(try await RepositorySnapshot.load(in: repo, options: options).commits.map(\.subject))
    }

    try await git("init", "-q", "-b", "main", in: origin)
    try await commit("base", in: origin)
    try await commit("plain", in: origin)
    try await git("clone", "-q", origin.path, repo.path, in: root)
    try await commit("upstream tip", in: origin)
    try await git("fetch", "-q", in: repo)
    try await git("checkout", "-q", "-b", "side", in: repo)
    try await commit("side tip", in: repo)
    try await git("checkout", "-q", "main", in: repo)
    try await git("merge", "-q", "--no-ff", "-m", "local merge", "side", in: repo)
    try await commit("lost", in: repo)
    try await git("reset", "-q", "--hard", "HEAD~1", in: repo)

    try await git("checkout", "-q", "-b", "other", "origin/main", in: repo)
    try await commit("not merged", in: repo)
    try await git("checkout", "-q", "main", in: repo)

    let focused = try await subjects { $0.focusOnCurrentBranch = true; $0.showLostCommits = true }
    // Commits without a branch or tag, and the ones merged into the branch, are part of it.
    #expect(focused == ["base", "plain", "upstream tip", "side tip", "local merge"])
    #expect(try await subjects { $0.focusOnCurrentBranch = true; $0.firstParentOnly = true }
        == ["base", "plain", "upstream tip", "local merge"])

    #expect(try await subjects { _ in }
        == ["base", "plain", "upstream tip", "side tip", "local merge", "not merged"])
    #expect(try await subjects { $0.showLostCommits = true }.contains("lost"))
    #expect(try await !subjects { $0.decoratedOnly = true }.contains("lost"))

    // Without an upstream, and with a detached HEAD, focus still shows HEAD.
    try await git("checkout", "-q", "side", in: repo)
    #expect(try await subjects { $0.focusOnCurrentBranch = true }.contains("side tip"))
    try await git("checkout", "-q", "--detach", in: repo)
    #expect(try await subjects { $0.focusOnCurrentBranch = true }.contains("side tip"))
}
