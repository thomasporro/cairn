import Foundation
import Testing
@testable import GitCore

@Test func localChangesFilterMatchesPathAndOriginalPath() {
    let changes = [
        LocalChange(index: .modified, workTree: .none, path: "Sources/App.swift", originalPath: ""),
        LocalChange(index: .renamed, workTree: .none, path: "Sources/NewName.swift", originalPath: "Sources/OldName.swift"),
        LocalChange(index: .none, workTree: .modified, path: "README.md", originalPath: ""),
    ]

    #expect(SearchFilters.filterLocalChanges(changes, query: "").count == 3)
    #expect(SearchFilters.filterLocalChanges(changes, query: "app").map(\.path) == ["Sources/App.swift"])
    #expect(SearchFilters.filterLocalChanges(changes, query: "oldname").map(\.path) == ["Sources/NewName.swift"])
    #expect(SearchFilters.filterLocalChanges(changes, query: "nonexistent").isEmpty)
}

@Test func fileChangesFilterMatchesCaseInsensitively() {
    let files = [
        FileChange(status: "M", path: "Sources/GitCore/CommitSearch.swift"),
        FileChange(status: "A", path: "Sources/CairnMac/DiffView.swift"),
    ]

    #expect(SearchFilters.filterFileChanges(files, query: "   ").count == 2)
    #expect(SearchFilters.filterFileChanges(files, query: "diffview").map(\.path) == ["Sources/CairnMac/DiffView.swift"])
}

@Test func sidebarSubmoduleAndWorktreeFilters() {
    var sub1 = Submodule(path: "vendor/libgit", sha: "abc1234", status: .normal)
    sub1.branch = "main"
    sub1.url = "https://example.com/libgit.git"
    var sub2 = Submodule(path: "deps/icons", sha: "def5678", status: .notInitialized)
    sub2.branch = "v2"
    sub2.url = "https://example.com/icons.git"
    let subs = [sub1, sub2]
    #expect(SearchFilters.filterSubmodules(subs, query: "libgit").map(\.path) == ["vendor/libgit"])
    #expect(SearchFilters.filterSubmodules(subs, query: "v2").map(\.path) == ["deps/icons"])

    var wt1 = Worktree(path: "/tmp/repo")
    wt1.branch = "refs/heads/main"
    var wt2 = Worktree(path: "/tmp/repo-hotfix")
    wt2.branch = "refs/heads/hotfix/search"
    let worktrees = [wt1, wt2]
    #expect(SearchFilters.filterWorktrees(worktrees, query: "hotfix").map(\.path) == ["/tmp/repo-hotfix"])
    #expect(SearchFilters.filterWorktrees(worktrees, query: "main").map(\.path) == ["/tmp/repo"])
}

@Test func recentSearchHistoryDeduplicatesAndCaps() {
    var recent: [String] = []
    recent = SearchFilters.recordRecentQuery("alpha", into: recent, limit: 3)
    recent = SearchFilters.recordRecentQuery("beta", into: recent, limit: 3)
    recent = SearchFilters.recordRecentQuery("gamma", into: recent, limit: 3)
    recent = SearchFilters.recordRecentQuery("alpha", into: recent, limit: 3)
    #expect(recent == ["alpha", "gamma", "beta"])

    recent = SearchFilters.recordRecentQuery("delta", into: recent, limit: 3)
    #expect(recent == ["delta", "alpha", "gamma"])
}

@Test func diffSearchMatchesUnifiedAndSideBySideLines() {
    let patch = """
    @@ -1,3 +1,4 @@
     let greeting = "Hello"
    -let target = "foo"
    +let target = "FooBar"
    +let extra = "bar"
    """
    let diff = TextDiffCommand.parse(patch).textDiff!

    let insensitive = DiffSearch.matchingLineIndices(in: diff, query: "foo", caseSensitive: false)
    #expect(insensitive.count == 2)

    let sensitive = DiffSearch.matchingLineIndices(in: diff, query: "Foo", caseSensitive: true)
    #expect(sensitive.count == 1)

    let rows = diff.sideBySideRows()
    let sbsHits = DiffSearch.matchingSideBySideRowIndices(in: rows, query: "bar", caseSensitive: false)
    #expect(sbsHits.count == 2)

    let ranges = DiffSearch.matchRanges(in: "foo Foo FOO", query: "foo", caseSensitive: false)
    #expect(ranges.count == 3)
}

@Test func commitSearchSupportsCaseSensitiveAndRegexFlags() {
    let csArgs = CommitSearch.args(query: "Fix", mode: .message, onlyCurrentBranch: false, caseSensitive: true, useRegex: false)
    #expect(!csArgs.contains("-i"))
    #expect(csArgs.contains("--fixed-strings"))

    let regexArgs = CommitSearch.args(query: "^feat\\(.*\\):", mode: .message, onlyCurrentBranch: false, caseSensitive: false, useRegex: true)
    #expect(regexArgs.contains("--extended-regexp"))
    #expect(regexArgs.contains("--grep=^feat\\(.*\\):"))
    #expect(regexArgs.contains("-i"))
}

@Test func commitWarnsOnDetachedHeadAndFilesHiddenByTheFilter() {
    let changes = [
        LocalChange(index: .modified, workTree: .none, path: "a.swift"),
        LocalChange(index: .modified, workTree: .none, path: "b.txt"),
        // Staged and unstaged parts of one file count once.
        LocalChange(index: .modified, workTree: .modified, path: "b.txt"),
    ]
    func messages(detached: Bool = false, _ filter: String) -> [String] {
        CommitWarnings.messages(isDetachedHead: detached, changes: changes, filter: filter)
    }
    #expect(messages("").isEmpty)
    #expect(messages("  ").isEmpty)
    #expect(messages(".").isEmpty)
    #expect(messages("swift") == ["The filter hides 1 of the 2 files in this commit. Hidden files will be committed too."])
    #expect(messages(detached: true, "").count == 1)
    #expect(messages(detached: true, "swift").count == 2)
}
