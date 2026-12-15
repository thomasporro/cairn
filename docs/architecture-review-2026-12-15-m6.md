# Architecture review, end of M6 (2026-12-15)

Survey: 22,571 lines of Swift across `GitCore` and `SourceGitMac`, 141 Swift Testing unit & integration tests (passing in ~2.2 s), 104 light & dark snapshots with 104/104 `check-layout.swift` passes, `PASS grid-lint`, and zero duplicated `private struct` names.

Most-changed files in 30 days: `docs/STORIES.md` (49), `Snapshot.swift` (47), `RepoModel.swift` (32), `ContentView.swift` (29), `SourceGitMacApp.swift` (25), `RepoSheet.swift` (22).
Largest files: `RepoModel.swift` (919), `Snapshot.swift` (703), `SidebarView.swift` (631), `LocalChangesView.swift` (625), `DiffView.swift` (553), `HistoryView.swift` (551), `TextDiff.swift` (543).

M6 benefited directly from the pre-M6 refactors (`RepositorySnapshot` and `LauncherModel.activeRepoForMenuCommand`): adding `isLFSEnabled`, `gitFlow`, and `bisectState` required only small additions to `RepositorySnapshot.load`, and all new M6 Git operations (`IgnoreAndAssumeUnchanged`, `PatchArchiveCommand`, `LFSCommand`, `GitFlowCommand`, `CustomActions`, `StatisticsCommand`, `BisectCommand`, `ConventionalCommit`) live cleanly in `GitCore` as pure, testable types. New repository actions stayed out of `RepoModel.swift` via `RepoModel+ContextActions.swift`.

## Extract context menu builders from large workspace views  [Worth exploring]

Files: `Sources/SourceGitMac/SidebarView.swift` (631 lines), `Sources/SourceGitMac/LocalChangesView.swift` (625 lines), `Sources/SourceGitMac/HistoryView.swift` (551 lines)
Signal: `SidebarView.swift` and `LocalChangesView.swift` crossed 600 lines during M6 as context menus (S-048, S-050, S-051, S-052, S-053, S-054, S-056) and drag-and-drop (S-049) landed.
Problem: Inline `.contextMenu { ... }` closures mix menu composition with row layout, making row views harder to scan and making shared menu sections (Copy, Custom Actions, Archive) repeat across views.
Proposal:
```swift
// Sources/SourceGitMac/ContextMenus.swift
struct BranchContextMenu: View { let branch: Branch; @Bindable var model: RepoModel; var body: some View { ... } }
struct CommitContextMenu: View { let commit: Commit; @Bindable var model: RepoModel; var body: some View { ... } }
struct LocalChangeContextMenu: View { let change: LocalChange; let isStaged: Bool; @Bindable var model: RepoModel; var body: some View { ... } }
```
Benefits: Drops `SidebarView`, `LocalChangesView`, and `HistoryView` back under 450 lines each and puts all context menu wording in one place.
Proof of same behavior: `swift test`, `tools/grid-lint.sh`, and full `tools/snap.sh` + `check-layout.swift`.
Plan: (1) extract `CommitContextMenu`; (2) extract `BranchContextMenu` / `TagContextMenu` / `RemoteContextMenu`; (3) extract `LocalChangeContextMenu`.

## Split `RepoModel.swift` feature extensions  [Worth exploring]

Files: `Sources/SourceGitMac/RepoModel.swift` (919 lines)
Signal: approaching the 1,000-line act threshold.
Problem: `RepoModel` still holds staging, commit, conflict, stash, history filter, and search methods in one 919-line file.
Proposal: Split cohesive method groups into `RepoModel+WorkingCopy.swift` (staging, commit, discard, conflicts) and `RepoModel+History.swift` (search, filters, stashes), following the existing `RepoModel+Groups.swift`, `RepoModel+Modules.swift`, and `RepoModel+ContextActions.swift` pattern.
Benefits: Each file stays under 350 lines with clear locality; zero API changes for views.
Proof of same behavior: `swift build`, `swift test`, and full snapshot sweep.
Plan: (1) move working-copy & conflict methods to `RepoModel+WorkingCopy.swift`; (2) move history search/filter & stash methods to `RepoModel+History.swift`.

## Snapshot harness split  [Speculative]

Files: `Sources/SourceGitMac/Snapshot.swift` (703 lines)
Signal: most-changed Swift file (47 commits); grew from 632 to 703 lines in M6.
Problem: Page preparers and `SELF` checks live in one file, though each function is self-contained.
Proposal: Move `SELF` checks into `SnapshotSelfChecks.swift` when the file passes 800 lines.

## Top recommendation

None is `Strong`, so no unattended refactor is applied at the end of M6. If the user wants to tidy up before starting "Later" features, **Extract context menu builders from large workspace views** and **Split `RepoModel.swift` feature extensions** are both low-risk, single-commit cleanups.

## Considered, not recommended

- **Fix `RevisionFilePreview.format` Swift 6 warning**: trivial one-line `nonisolated static func format(_ bytes: Int)` in `RevisionFilesView.swift` — worth doing in a quick cleanup commit, not an architectural refactor.
- **Unify `RepoUIState` and `Preferences`**: per-repo UI state (expanded folders, history filters, commit templates, custom actions) and global app preferences have different lifecycles and storage scopes; keeping them separate is cleaner.
