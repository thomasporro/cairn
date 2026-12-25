# Architecture

Cairn (SwiftUI) is a native macOS 26+ Git client organized into Swift Package targets with strict one-way dependencies.

## Targets & Dependency Direction

```
Sources/CairnMac      ──▶  Sources/GitCore  ──▶  Foundation / CoreServices (FSEvents)
Sources/cairn         ──▶  Sources/GitCore
Tests/GitCoreTests    ──▶  Sources/GitCore
```

- **`GitCore` (library, no SwiftUI/AppKit):**
  - Process runner (`Git.swift`) with `GIT_TERMINAL_PROMPT=0`, per-command `extraEnv` overrides (`GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`), and `GIT_ASKPASS` / `SSH_ASKPASS` wiring (`Askpass.swift`).
  - Command builders and parsers mirroring C# `../sourcegit/src/Commands/` & `Models/`: `Models.swift`, `LocalChanges.swift`, `TextDiff.swift`, `PatchApply.swift`, `CommitCommand.swift`, `DiscardCommand.swift`, `FetchCommand.swift`, `PullCommand.swift`, `PushCommand.swift`, `CommitGraph.swift`, `CommitDetail.swift`, `CheckoutCommand.swift`, `BranchCommand.swift`, `BranchTree.swift`, `TagCommand.swift`, `MergeCommand.swift`, `CommitSearch.swift`, `HistoryFilter.swift`, `RemoteCommand.swift`, `StashCommand.swift`, `CherryPickRevert.swift`, `Conflict.swift`, `ConflictEditor.swift`, `ResetCommand.swift`, `RebaseCommand.swift`, `InteractiveRebaseCommand.swift`, `TabSession.swift`, `CommandPalette.swift`, `Blame.swift`, `FileHistory.swift`, `CompareRevisions.swift`, `RevisionFiles.swift`, `ImageDiff.swift`, `RepositorySnapshot.swift`, `GCCommand.swift`, `SafeDirectoryCommand.swift`, `IgnoreAndAssumeUnchanged.swift`, `PatchArchiveCommand.swift`, `LFSCommand.swift`, `GitFlowCommand.swift`, `CustomActions.swift`, `StatisticsCommand.swift`, `BisectCommand.swift`, `ConventionalCommit.swift`.
  - Persistence & watching: `RecentRepositories.swift`, `RepoUIStateStore` (in `BranchTree.swift`), `RepoWatcher.swift` (FSEvents with 200 ms debounce and suspension hooks around app-triggered git writes).
- **`CairnMac` (macOS 26 SwiftUI app):**
  - App entry & menu commands (`CairnMacApp.swift`), askpass modal helper (`AskpassRunner.swift`).
  - Design system tokens & layout primitives (`UI/{Theme,Grid,Surfaces,Radius,Layout,WindowBehavior,AppearanceSettings}.swift`).
  - State & routing: `LauncherModel.swift` (app-level tabs, one `RepoModel` per tab, session saved via `GitCore/TabSession.swift`), `RepoModel.swift` (`@MainActor @Observable`), feature extensions `RepoModel+Groups.swift` (welcome groups), `RepoModel+Modules.swift` (submodules, worktrees), and `RepoModel+ContextActions.swift` (context menu actions, ignore/assume-unchanged, patches, LFS, Git Flow, custom actions, statistics, bisect), app preferences `AppSettings.swift` (`preferences.json`, global git config, open-in apps), unified sheet router `RepoSheet.swift` (`RepoSheet` enum + `RepoSheetContent`), app-level sheets `LauncherSheet` (palette, clone, init, trust).
  - Workspace views: `ContentView.swift`, `WelcomeView.swift`, `SidebarView.swift`, `HistoryView.swift`, `CommitDetailView.swift`, `CommitSearchBar.swift`, `LocalChangesView.swift`, `ConflictDetailView.swift`, `StashesView.swift`, `DiffView.swift`, `ImageDiffView.swift`, `RevisionFilesView.swift`, `RepositorySettingsView.swift` (Settings > Repositories, with `RepositorySettingsModel.swift`), `SyntaxHighlighter.swift`, `RepoTabBar.swift` (titlebar accessory), `CommandPaletteView.swift`, `SettingsView.swift`.
  - Modal sheets: `CheckoutSheet.swift`, `CreateBranchSheet.swift`, `BranchSheets.swift`, `SetUpstreamSheet.swift`, `TagSheets.swift`, `MergeSheet.swift`, `RemoteSheets.swift`, `StashSheet.swift`, `CherryPickRevertSheets.swift`, `ResetSheet.swift`, `RebaseSheet.swift`, `InteractiveRebaseSheet.swift`, `FetchSheet.swift`, `PullSheet.swift`, `PushSheet.swift`, `DiscardSheet.swift`, `ConflictEditorSheet.swift`, `ConflictPaneView.swift`, `BlameSheet.swift`, `FileHistorySheet.swift`, `CompareSheet.swift`, `CloneSheet.swift`, `InitSheet.swift`, `TrustRepositorySheet.swift`, `CleanupSheet.swift`, `SubmoduleSheets.swift`, `WorktreeSheets.swift`, `CommandLogSheet.swift`, `IgnoreSheets.swift`, `PatchArchiveSheets.swift`, `LFSSheets.swift`, `GitFlowSheets.swift`, `CustomActionSheets.swift`, `StatisticsSheet.swift`, `ConventionalCommitSheet.swift`.
  - Verification harness: `SeedData.swift` & `Snapshot.swift` (gated by `APP_SEED=1`, `APP_SNAPSHOT`, and `APP_STORE` pointing to `/tmp`), plus opt-in Unix socket debug bridge `DebugBridge.swift` (with protocol codec in `GitCore/DebugBridgeProtocol.swift`, dormant unless `CAIRN_DEBUG_SOCKET` or `CAIRN_DEBUG_BRIDGE=1` is set).

## Key Seams

1. **Unified sheet routing (`RepoSheet` + `RepoSheetContent`):** All repository modal sheets route through a single `model.activeSheet: RepoSheet?` and a single `.sheet(item:)` in `ContentView.swift`. Adding a new sheet adds one enum case and one view branch in `RepoSheet.swift` without editing `RepoModel` properties, `ContentView`, or `Snapshot.dismissSheets`.
2. **Testable storage paths:** `RecentRepositoryStore` and `RepoUIStateStore` accept custom file URLs so unit tests and `APP_STORE` snapshot runs never touch `~/Library/Application Support/Cairn/`. `PreferencesStore` does the same, and `GitConfig` takes a `globalFile` (`GIT_CONFIG_GLOBAL`) so snapshot runs never write `~/.gitconfig`.
3. **Watcher suspension:** `RepoModel.withWatcherSuspended` pauses `RepoWatcher` while the app runs mutating git commands, then triggers a single deterministic `reload()`.
4. **Design tokens & layout probes:** All visual constants live under `Sources/CairnMac/UI/` and are enforced by `tools/grid-lint.sh` and `tools/check-layout.swift`.
5. **Tabs (`LauncherModel`):** the main window shows `launcher.active` (one `RepoModel` per tab). The tab strip is an `NSTitlebarAccessoryViewController`, so split-view columns move below it. Open tabs persist through `GitCore/TabSessionStore`.
6. **Working tree as a revision:** `CompareRevisions` and `DiffTarget.revisions` treat an empty revision as the working tree (`-R <end>` / `<start>`), and `ImageDiff.sources` uses the same convention.
7. **Command log:** every `Git.runCapture` / `Git.runStreaming` process is recorded in `GitCore/CommandLog.shared` (in memory, last 1000). `CommandLogFeed` mirrors it on the main actor for the Command Log sheet.
8. **Opening another repository from a page:** `LauncherModel` gives each `RepoModel` an `openInTab` closure, used by submodules and worktrees.
9. **Unified menu command routing (`LauncherModel.activeRepoForMenuCommand` + `RepoModel` request methods):** All menu commands in `CairnMacApp.swift` route directly through `LauncherModel` and `RepoModel` request methods instead of `FocusedValueKey` bridges. `RepoTabBarAccessory` tracks the main `NSWindow` key state (`launcher.isMainWindowKey`), so repository and view menu commands are disabled and no-op while Settings or a sheet is key, while `⌘W` falls back to closing the key window.
10. **Repository snapshot loader (`GitCore/RepositorySnapshot.swift`):** `RepositorySnapshot.load(in:ref:filters:)` runs all parallel git queries and parsing (branches, remotes, tags, stashes, commits, commit graph, local changes, issue tracker rules, submodules, linked worktrees, in-progress state, LFS detection, Git Flow config, and bisect state) in `GitCore` as one `Sendable` value. `RepoModel.reload()` awaits it and applies the result on `@MainActor`.
11. **Opt-in E2E debug bridge (`GitCore/DebugBridgeProtocol.swift` + `CairnMac/DebugBridge.swift`):** Dormant in normal launches (zero sockets or background listeners). When launched with `CAIRN_DEBUG_SOCKET=/tmp/<name>.sock` (or `CAIRN_DEBUG_BRIDGE=1`), exposes a newline-delimited JSON protocol over a Unix domain socket to inspect live `LauncherModel`/`RepoModel` state, drive tabs/pages/staging/commits/search/sheets, invoke real `NSApp.mainMenu` items, and quit cleanly.

## Running Automated E2E Tests

```bash
. tools/isolated-env.sh && ./build.sh && tools/e2e-test.sh
```

`tools/e2e-test.sh` creates isolated temporary git repositories, an isolated `APP_STORE`, an isolated `GIT_CONFIG_GLOBAL`, and a per-run Unix socket under `/tmp/`, launches `~/Applications/Cairn.app/Contents/MacOS/Cairn` (override with `CAIRN_APP_BIN`), asserts live app state across tabs, `cairn://` URLs, staging/committing, history search, sheets, `NSApp.mainMenu` invocation, and the Settings-window guard, and cleans up all temporary files and processes on exit.
