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
