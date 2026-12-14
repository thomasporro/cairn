# Architecture Review — 2026-12-14 (End of M3)

## Survey summary

- **Codebase size:** 13,963 lines across `Sources/GitCore` and `Sources/SourceGitMac` (76 tests in `Tests/GitCoreTests`, 27 screens / 54 layout checks).
- **Top churn (last 30 days):** `Snapshot.swift` (20), `ContentView.swift` (19), `RepoModel.swift` (17), `HistoryView.swift` (10), `SidebarView.swift` (9), `RepoSheet.swift` (7).
- **Largest files:** `RepoModel.swift` (803 lines), `DiffView.swift` (551 lines), `TextDiff.swift` (543 lines), `LocalChangesView.swift` (464 lines), `HistoryView.swift` (435 lines).
- **Duplicated `private struct` names:** none.
- **M2 refactor outcome:** `RepoSheet` absorbed all 7 new M3 modal flows cleanly with zero modal-flag churn in `RepoModel` and zero `.sheet` modifier growth in `ContentView`.

---

## Separate app-level `LauncherModel` from per-tab `RepoModel`  [Worth exploring]

- **Files:** `Sources/SourceGitMac/RepoModel.swift` (803 lines), `Sources/SourceGitMac/SourceGitMacApp.swift` (246 lines), `Sources/SourceGitMac/ContentView.swift` (200 lines)
- **Signal:** `RepoModel.swift` is 803 lines (below the 1,000-line act threshold) and the very next story (`S-031 Repository tabs`) introduces multiple concurrent open repositories in one window.
- **Problem:** `RepoModel` currently holds both app-wide state (`recentRepositories`, `recentStore`, `settingsTab`) and per-repository state (`url`, branches, stashes, commits, watcher, `activeSheet`). Multi-tab support cannot duplicate `recentRepositories` or `settingsTab` per tab.
- **Proposal:**
  ```swift
  @MainActor @Observable
  final class LauncherModel {
      var tabs: [RepoTab] = []
      var activeTabID: RepoTab.ID?
      var recentRepositories: [RepositoryEntry] = []
      var settingsTab: SettingsTab = .appearance
      func openTab(for url: URL)
      func closeTab(_ id: RepoTab.ID)
  }
  ```
- **Benefits:** Clean ownership boundary for M4 tabs (`S-031`) and global command palette (`S-032`).
- **Proof of same behavior:** Full test suite + 27-screen snapshot sweep.
- **Plan:** Implement directly as part of `S-031 Repository tabs` so the tab interface is designed against real multi-tab persistence and shortcut requirements rather than a single-tab wrapper.

---

## Feature-scoped sub-models (`WorkingCopyModel`, `HistoryModel`)  [Worth exploring]

- **Files:** `Sources/SourceGitMac/RepoModel.swift` (803 lines)
- **Signal:** `RepoModel.swift` grew from 692 → 803 lines across M3 (+111 lines for stashes and in-progress conflict controls).
- **Problem:** If M4 (`S-033`–`S-038`) pushes `RepoModel.swift` past 1,000 lines, observation fan-out and file navigation will degrade.
- **Proposal:** Extract `WorkingCopyModel` and `HistoryModel` if `RepoModel.swift` crosses 1,000 lines during M4.

---

## Top recommendation

No `[Strong]` refactor required at the end of M3 — the codebase is well-structured, `RepoSheet` eliminated sheet churn, all `GitCore` modules stay under 550 lines, and all 76 tests + 54 layout checks pass. Proceed directly to **M4 (`S-031 Repository tabs`)**, using the `LauncherModel` split above as the design for `S-031`.

## Considered, not recommended

- **Splitting `DiffView.swift` (551 lines) or `TextDiff.swift` (543 lines):** Both are cohesive single-domain files under the 600-line trigger.
