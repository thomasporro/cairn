# Architecture

SourceGit (SwiftUI) is a native macOS 26+ Git client organized into two Swift Package targets with strict one-way dependencies.

## Targets & Dependency Direction

```
Sources/SourceGitMac  ──▶  Sources/GitCore  ──▶  Foundation / CoreServices (FSEvents)
Tests/GitCoreTests    ──▶  Sources/GitCore
```

- **`GitCore` (library, no SwiftUI/AppKit):**
  - Process runner (`Git.swift`) with `GIT_TERMINAL_PROMPT=0`, per-command `extraEnv` overrides (`GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`), and `GIT_ASKPASS` / `SSH_ASKPASS` wiring (`Askpass.swift`).
  - Command builders and parsers mirroring C# `../sourcegit/src/Commands/` & `Models/`: `Models.swift`, `LocalChanges.swift`, `TextDiff.swift`, `PatchApply.swift`, `CommitCommand.swift`, `DiscardCommand.swift`, `FetchCommand.swift`, `PullCommand.swift`, `PushCommand.swift`, `CommitGraph.swift`, `CommitDetail.swift`, `CheckoutCommand.swift`, `BranchCommand.swift`, `BranchTree.swift`, `TagCommand.swift`, `MergeCommand.swift`, `CommitSearch.swift`, `HistoryFilter.swift`, `RemoteCommand.swift`, `StashCommand.swift`, `CherryPickRevert.swift`, `Conflict.swift`, `ResetCommand.swift`, `RebaseCommand.swift`, `InteractiveRebaseCommand.swift`.
  - Persistence & watching: `RecentRepositories.swift`, `RepoUIStateStore` (in `BranchTree.swift`), `RepoWatcher.swift` (FSEvents with 200 ms debounce and suspension hooks around app-triggered git writes).
- **`SourceGitMac` (macOS 26 SwiftUI app):**
  - App entry & menu commands (`SourceGitMacApp.swift`), askpass modal helper (`AskpassRunner.swift`).
  - Design system tokens & layout primitives (`UI/{Theme,Grid,Surfaces,Radius,Layout,WindowBehavior,AppearanceSettings}.swift`).
  - State & routing: `LauncherModel.swift` (app-level tabs, one `RepoModel` per tab, session saved via `GitCore/TabSession.swift`), `RepoModel.swift` (`@MainActor @Observable`), unified sheet router `RepoSheet.swift` (`RepoSheet` enum + `RepoSheetContent`).
  - Workspace views: `ContentView.swift`, `WelcomeView.swift`, `SidebarView.swift`, `HistoryView.swift`, `CommitDetailView.swift`, `CommitSearchBar.swift`, `LocalChangesView.swift`, `ConflictDetailView.swift`, `StashesView.swift`, `DiffView.swift`, `SettingsView.swift`.
  - Modal sheets: `CheckoutSheet.swift`, `CreateBranchSheet.swift`, `BranchSheets.swift`, `SetUpstreamSheet.swift`, `TagSheets.swift`, `MergeSheet.swift`, `RemoteSheets.swift`, `StashSheet.swift`, `CherryPickRevertSheets.swift`, `ResetSheet.swift`, `RebaseSheet.swift`, `InteractiveRebaseSheet.swift`, `FetchSheet.swift`, `PullSheet.swift`, `PushSheet.swift`, `DiscardSheet.swift`.
  - Verification harness: `SeedData.swift` & `Snapshot.swift` (gated by `APP_SEED=1`, `APP_SNAPSHOT`, and `APP_STORE` pointing to `/tmp`).

## Key Seams

1. **Unified sheet routing (`RepoSheet` + `RepoSheetContent`):** All repository modal sheets route through a single `model.activeSheet: RepoSheet?` and a single `.sheet(item:)` in `ContentView.swift`. Adding a new sheet adds one enum case and one view branch in `RepoSheet.swift` without editing `RepoModel` properties, `ContentView`, or `Snapshot.dismissSheets`.
2. **Testable storage paths:** `RecentRepositoryStore` and `RepoUIStateStore` accept custom file URLs so unit tests and `APP_STORE` snapshot runs never touch `~/Library/Application Support/SourceGit/`.
3. **Watcher suspension:** `RepoModel.withWatcherSuspended` pauses `RepoWatcher` while the app runs mutating git commands, then triggers a single deterministic `reload()`.
4. **Design tokens & layout probes:** All visual constants live under `Sources/SourceGitMac/UI/` and are enforced by `tools/grid-lint.sh` and `tools/check-layout.swift`.
