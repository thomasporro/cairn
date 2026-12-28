# Cairn (SwiftUI)

Native macOS Git client (based on SourceGit C#/Avalonia at `../sourcegit`).

Before you port or change a feature, look it up in `docs/PORTING.md`: how it differs from C#, which files hold it, and the folder map. Keep SourceGit's git arguments and output formats. Backlog: `docs/STORIES.md`. How the code fits together: `ARCHITECTURE.md`. Terms: `docs/GLOSSARY.md`.

Design rules: `design/DESIGN-SYSTEM.md`. Use its tokens; never raw colors, radii, or durations.

Code rules:

- `Sources/GitCore` runs git and parses its output; `Sources/CairnMac` is the app. Only GitCore has unit tests, so put logic there. One test: `swift test --filter <name>`.
- Run git through `Git`, never your own `Process`: it saves the Recover Lost Work copy and fills the Command Log. A new command that removes work also needs a case in `RecoveryPlan.parse`.
- Run a git command that talks to a remote in `RemoteCommand.signedIn`, so that accounts sign in. One that creates commits or annotated tags must be in `CommitIdentity.isNeeded`.
- In the app, wrap git commands that change the repository in `RepoModel.withWatcherSuspended`, then call `reload()`.
- A new repository sheet needs a `RepoSheet` case and its branch in `RepoSheetContent`. Its buttons take key and tooltip from `.sheetKey`.
- A new shortcut needs a `Shortcut` case (`KeyboardShortcuts.swift`). Put `.onShortcut` on the list itself, not around a filter field.
- A new setting needs a `SettingsItem` case, also in its `allCases`, and `.settingsItem(…)` on its row.
- Views ask `RepoModel.page`, not `sidebarSelection`, what the main area shows. With several commits selected, `selectedCommit` is still the one the detail pane follows.
- Put text in the commit editor through `CommitEditorLocator.replaceText`, so that it can be undone.

Build & verify, from this checkout's top folder. Always load `tools/isolated-env.sh` first, in every shell: without it, `./build.sh` replaces the user's `~/Applications/Cairn.app` and the tests run on whatever checkout was built last.

```sh
swift test && tools/grid-lint.sh
. tools/isolated-env.sh && ./build.sh && tools/e2e-test.sh
. tools/isolated-env.sh && ./build.sh && tools/snap.sh && swift tools/check-layout.swift "$CAIRN_SHOTS"/*-layout.json
```

Snapshots: while you work, take only the pages you changed: `. tools/isolated-env.sh && ./build.sh && APP_SNAPSHOT_PAGES=history,settings tools/snap.sh` (names: `allPages` in `Snapshot.swift`, plus `settings`). Run all pages once, at the end and in the background: 10–15 minutes, more while another checkout takes snapshots.

Branches: start from `origin/develop` and open pull requests into `develop`, never `main` (it is the latest release). Never push to `develop` directly. Before you open a pull request that changes code, not only docs, review the branch against `origin/develop` (Claude Code: `/code-review`; other agents: read the whole diff for bugs) and fix what you find. When you change a decision in `CairnMac` (when to warn, ask or refresh), move it into `GitCore` with a test. When users notice a change, add a line under "Unreleased" in `CHANGELOG.md`; for something still unreleased, edit its line instead. Details: `CONTRIBUTING.md`, `docs/RELEASING.md`.

Never interrupt the user while testing: `tools/snap.sh` and `tools/e2e-test.sh` run behind their windows without taking focus (`TestRun.swift`), so use those. Do not run `./build.sh --open`, `open` Cairn, or quit the user's running copy unless they ask. In app code call `TestRun.bringForward`, never `NSApp.activate()`.
