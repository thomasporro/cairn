# Architecture review, 2026-12-16

Run after the bug-fix pass against SourceGit v2026.25. Signal: four app files over 800 lines,
`RepoModel.swift` at 1,665.

## Split the repository model by topic  [Strong, done]

Files: `RepoModel.swift` (1,665 -> 942 lines), now with `+Search`, `+Checkout`, `+LocalChanges`,
`+Commands` next to the existing `+Groups`, `+Modules`, `+ContextActions`.
Problem: staging, search, checkout and menu entry points sat in one file.
Same behavior: code only moved; unit tests, snapshots and the end-to-end script pass.

## One view per reason to redraw  [Strong, done]

Files: `CommitBox.swift` (from `LocalChangesView`), `SidebarRows.swift`, `DiffBodies.swift`,
`CommitHistoryRow.swift`.
Problem: the commit message editor lived in the body that builds the file lists, so each key press
rebuilt them.

## Load status apart from history  [Worth exploring]

Files: `GitCore/RepositorySnapshot.swift`.
Problem: `RepositorySnapshot.load` waits for `git status`. On a 38,000-file repository status takes
330 ms and everything else 200 ms, so History could show 130 ms sooner.
Not done: the two halves would arrive at different times, and every reader of the model must cope.

## Considered, not recommended

- Splitting `SyntaxLexer.swift` (1,015 lines): one deep module with a two-function interface.
- Splitting `Snapshot.swift` and `DebugBridge.swift`: test tooling, one long list each.

## Speed, release build, 30,000 commits and 38,000 files

| Action | Before | After |
| --- | ---: | ---: |
| File filter in the Files tab, per key press ("file1") | 450 ms | 53 ms |
| Find in a 5,000-line diff, per render | 31 ms | 0 ms (10 ms for a new query) |
| Command log entry for 20 MB of output | 14 ms | 0.04 ms |
| Commit message key press, 20,000 changed files, tree mode | 28 ms of tree building | 0 ms |
