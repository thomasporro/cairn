# Architecture Review — 2026-12-14 (End of M2)

## Survey summary

- **Codebase size:** 10,483 lines across `Sources/GitCore` and `Sources/SourceGitMac` (62 tests in `Tests/GitCoreTests`).
- **Top churn (last 30 days):** `RepoModel.swift` (14 commits), `ContentView.swift` (14 commits), `Snapshot.swift` (12 commits), `SidebarView.swift` (6 commits), `SourceGitMacApp.swift` (6 commits).
- **Largest files:** `RepoModel.swift` (692 lines), `TextDiff.swift` (527 lines), `LocalChangesView.swift` (425 lines), `HistoryView.swift` (416 lines), `CommitGraph.swift` (401 lines).
- **Duplicated `private struct` names:** none.

---

## Unified repository sheet routing (`RepoSheet`)  [Strong]

- **Files:** `Sources/SourceGitMac/RepoModel.swift` (692 lines), `Sources/SourceGitMac/ContentView.swift` (231 lines), `Sources/SourceGitMac/LocalChangesView.swift` (425 lines), `Sources/SourceGitMac/Snapshot.swift` (333 lines)
- **Signal:** `RepoModel.swift` passed 600 lines (692 lines), and both `RepoModel.swift` and `ContentView.swift` churned in 14 consecutive commits during M1–M2 — every story that added a sheet touched both files plus `Snapshot.dismissSheets`.
- **Problem:** 16 separate modal flags/optionals live on `RepoModel` (`showFetchSheet`, `showPullSheet`, `showPushSheet`, `showAddRemoteSheet`, `pendingEditRemote`, `pendingDeleteRemote`, `pendingCheckoutBranch`, `pendingCreateBranchBase`, `pendingRenameBranch`, `pendingSetUpstreamBranch`, `pendingDeleteBranches`, `pendingCreateTagCommit`, `pendingPushTag`, `pendingDeleteTag`, `pendingMergeBranch`, `pendingDiscardChanges`), mirrored by 15 sibling `.sheet(...)` modifiers on `ContentView`, 1 on `LocalChangesView`, 10+ reset lines in `closeRepository()` (already missing newly added properties), and 16 reset lines in `Snapshot.dismissSheets`. M3 (`S-023`–`S-029`) will add ~8 more sheets (stash, cherry-pick, revert, reset, rebase, interactive rebase).
- **Proposal:**
  ```swift
  enum RepoSheet: Identifiable {
      case fetch, pull, push, addRemote
      case editRemote(Remote), deleteRemote(Remote)
      case checkout(Branch), createBranch(BranchBase), renameBranch(Branch)
      case setUpstream(Branch), deleteBranches(DeleteBranchesRequest)
      case createTag(Commit), pushTag(Tag), deleteTag(Tag)
      case merge(Branch), discard([LocalChange])
      var id: String { ... }
  }
  // RepoModel: var activeSheet: RepoSheet?
  // ContentView: .sheet(item: $model.activeSheet) { RepoSheetContent(sheet: $0, model: model) }
  ```
- **Benefits:** Adding any M3/M4 sheet touches only `RepoSheet.swift` (1 enum case + 1 switch branch); zero edits to `RepoModel` stored properties, `ContentView`, `closeRepository()`, or `Snapshot.dismissSheets`. Mutually exclusive modal presentation becomes a compile-time invariant, preventing macOS SwiftUI sibling `.sheet` collisions.
- **Proof of same behavior:** All 62 `swift test` tests pass, `tools/grid-lint.sh` passes, and full `tools/snap.sh` + `swift tools/check-layout.swift` passes across all 19 screens (38 light/dark layout JSONs).
- **Plan:** Single refactor commit: create `RepoSheet.swift`, migrate `RepoModel`, `ContentView`, `LocalChangesView`, `SidebarView`, `HistoryView`, and `Snapshot`, and document the seam in `ARCHITECTURE.md`.

---

## Feature-scoped sub-models under `RepoModel` (`WorkingCopyModel`, `HistoryModel`)  [Worth exploring]

- **Files:** `Sources/SourceGitMac/RepoModel.swift` (692 lines)
- **Signal:** `RepoModel.swift` is 692 lines and owns working-copy staging/commit state, commit history/graph/search state, branch tree state, and file watching in one `@Observable` type.
- **Problem:** As M3 adds stashes (`S-023`–`S-024`) and in-progress conflict/rebase/cherry-pick state (`S-026`–`S-029`), `RepoModel` will cross 1,000 lines and couple unrelated view invalidations.
- **Proposal:** Extract `@Observable final class WorkingCopyModel` (unstaged/staged lists, staging/unstaging, discard, commit composer, conflict resolution) and `@Observable final class HistoryModel` (commits, commit graph, filters, search) owned by `RepoModel`.
- **Benefits:** Keeps each model under ~350 lines and narrows observation fan-out between `LocalChangesView` and `HistoryView`.
- **Proof of same behavior:** Full test suite + snapshot sweep across all pages.
- **Plan:** Defer until M3 starts (`S-023`/`S-026`) so `WorkingCopyModel` is shaped around real stash and conflict state rather than speculative interfaces.

---

## Top recommendation

Apply **Unified repository sheet routing (`RepoSheet`)** (`[Strong]`) now at the end of M2, before M3 adds ~8 more modal flows.

## Considered, not recommended

- **Splitting `Sources/GitCore/TextDiff.swift` (527 lines):** Cohesive single-responsibility diff engine with zero churn in M2; splitting would add shallow wrappers.
- **Protocolizing `Git.run` for mock unit tests:** Current integration tests run against real disposable `/tmp` git repositories in ~1.2s total and catch real git CLI argument/exit-code behavior that mocks would miss.
