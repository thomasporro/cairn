# Architecture review, end of M5 (2026-12-14)

Survey: 18,345 lines of Swift. Most-changed files in 30 days: `Snapshot.swift` (38 commits), `ContentView.swift` (26), `RepoModel.swift` (25), `SourceGitMacApp.swift` (16), `Layout.swift` and `RepoSheet.swift` (14 each).
Largest files: `RepoModel.swift` 850, `Snapshot.swift` 632, `DiffView.swift` 553, `TextDiff.swift` 543, `SidebarView.swift` 532.
No duplicated `private struct` names. Fix log: two entries, in different areas.

M5 kept git logic in GitCore: `RepositoryGroups`, `Preferences`/`GitConfig`, `RepositoryConfig`, `Submodules`, `Worktrees` and `CommandLog` are plain types with tests. Snapshot mode no longer writes real UserDefaults or `~/.gitconfig`: `AppSettings` keeps both in /tmp.

## Repository load as one GitCore value  [Worth exploring]

Files: Sources/SourceGitMac/RepoModel.swift (850 lines), `reload()`
Signal: file over 600 lines; S-045 and S-046 each widened the same `async let` tuple in `reload()`.
Problem: `reload()` runs 10 parallel loads and then assigns 12 properties on the main actor. Every new sidebar section edits this function, and it can only be tested through the app.
Proposal:
```swift
// GitCore
public struct RepositoryState: Sendable {
    public var branches: [Branch]; public var remotes: [Remote]; public var tags: [Tag]
    public var stashes: [Stash]; public var commits: [Commit]; public var localChanges: [LocalChange]
    public var issueTrackerRules: [IssueTrackerRule]; public var submodules: [Submodule]
    public var worktrees: [Worktree]; public var inProgress: InProgressState?
    public static func load(in repo: URL, ref: String?, filters: [HistoryFilter]) async throws -> RepositoryState
}
// RepoModel.reload(): let state = try await RepositoryState.load(...); apply(state)
```
Benefits: a new section touches GitCore plus one `apply` line. The load gets a swift-testing test on a temp repo. `RepoModel` drops about 60 lines.
Proof of same behavior: full `swift test`, snapshot sweep with identical SELF lines, and the `real-repo` PERF line on t3code (about 0.8 to 1.1 s today).
Plan: (1) add `RepositoryState.load` and a test; (2) switch `reload()` to it; (3) delete the old tuple code.

## One way to route menu commands  [Worth exploring]

Files: Sources/SourceGitMac/SourceGitMacApp.swift, ContentView.swift
Signal: carried over from the M4 review. M5 added 4 more menu items that use `launcher.active` directly (Repository Settings, Command Log, Open in Terminal and Open in Editor), next to the `FocusedValue` closures.
Problem: there are still two routing styles, and each new item picks one.
Proposal and plan: unchanged from `architecture-review-2026-12-14-m4.md`.

## Snapshot harness split  [Speculative]

Files: Sources/SourceGitMac/Snapshot.swift (632 lines)
Signal: most-changed file; each story adds one page case and often a self-check.
Problem: none yet beyond length. Page preparers and self-checks are independent functions.
Proposal: move the self-checks into `SnapshotSelfChecks.swift` when the file passes 800 lines.

## Top recommendation

None is Strong, so nothing is applied in this unattended loop. If the user picks one, do "Repository load as one GitCore value" next: it has the best leverage for M6 (more sidebar data) and can be tested.

## Considered, not recommended

- Merge `ThemeStore` (accent, UserDefaults) into `AppSettings`: it works, and it doesn't write in snapshot mode because `didSet` doesn't run in `init`. Merge it only when the accent moves into `preferences.json`.
- Split `SidebarView.swift` (532 lines): its row types are already separate structs, and the file reads top-down.
- A protocol for `Git` to fake processes in tests: real temp repos are fast (110 tests in about 2 s) and cover the parsing.
