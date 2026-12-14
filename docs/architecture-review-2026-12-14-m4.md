# Architecture review — end of M4 (2026-12-14)

Survey: 8 stories (S-031–S-038) landed in 9 commits, +2,250 lines. New GitCore modules (`TabSession`, `CommandPalette`, `Blame`, `FileHistory`, `CompareRevisions`, `RevisionFiles`, `ImageDiff`) are each one pure parser plus a `load` call, all with tests (91 total). Hot spots by commits this milestone: `Snapshot.swift` (8), `UI/Layout.swift` (7), `SourceGitMacApp.swift`, `RepoSheet.swift`, `RepoModel.swift`, `ContentView.swift` (3 each). `RepoModel.swift` is 834 lines (act at 1,000). No duplicated `private struct`s. `LauncherModel` (S-031) took the app-level tab state out of the per-repo model as proposed at M3.

## One way to route menu commands  [Worth exploring]

Files: `Sources/SourceGitMac/SourceGitMacApp.swift` (~330 lines), `ContentView.swift` (`ViewCommandsBridge`, `RepoCommandsBridge`)
Signal: two mechanisms for the same job. 14 `FocusedValueKey`s plus two bridge modifiers forward closures, while 6 of the S-038 commands call `launcher.active` directly.
Problem: adding a menu command needs a key, a `FocusedValues` property, an `@FocusedValue` and a bridge entry (4 places) on the old path, or one line on the new path. The rules for which to use are unwritten.
Proposal:
```swift
extension RepoModel {
    /// Menu command entry points; each checks its own preconditions.
    func showPage(_ s: SidebarSelection)
    func requestFetch(); func requestPull(); func requestPush(); func requestStash()
}
// Commands call launcher.active.requestFetch() etc.; delete the 14 keys and both bridges.
```
Benefits: locality (one place per command), roughly 150 lines deleted, preconditions move into `RepoModel` where tests can reach them.
Risk: focused values are nil while Settings is key, so commands are no-ops there today; the direct path would act on the active tab. Needs `.disabled` driven by `launcher.active` state to keep that.
Proof of same behavior: the `SELF C# hotkeys in menus` snapshot check, full snapshot sweep, manual check that menu items do nothing from Settings.
Plan: 1) add `RepoModel` request methods; 2) move commands over; 3) delete keys and bridges.

## Snapshot harness growth  [Speculative]

Files: `Sources/SourceGitMac/Snapshot.swift` (500 lines)
Signal: touched by every story; a per-page `switch` plus self-checks.
Proposal: a `[String: (RepoModel) async -> Void]` page table split by milestone file. It doesn't pay off yet, because each page is 3–8 lines and grep finds them.

## Top recommendation

None is `Strong`. The command-routing card is the best next step. It is a deliberate behavior-preserving cleanup, worth doing before M5 adds Clone (⌘R) and terminal commands, but it changes what menus do while Settings is focused, so it needs the user's call.

## Considered, not recommended

- Splitting `RepoModel.swift` (834 lines): still below 1,000 and cohesive per repo. Revisit at 1,000.
- Moving `SyntaxHighlighter` to a grammar library: the regex highlighter is marked `shortcut:`. Upgrade only if users ask.
- Making `RevisionFiles.tree` lazy per folder: marked `shortcut:`. Measure on a large repo first.
