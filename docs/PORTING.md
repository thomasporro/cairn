# Cairn and SourceGit

Cairn is a native macOS Git client based on SourceGit (C#/Avalonia). It is a full rewrite in Swift/SwiftUI: no C# code is linked or called. It keeps SourceGit's git commands and output parsing, and adds features of its own (marked "Not in C#" below).

## Reference implementation

The original C# app lives at `../sourcegit` (https://github.com/sourcegit-org/sourcegit, ported from `master` @ 197646fd, release v2026.25).
Read it before porting a feature; keep the same git CLI arguments and output formats.

| C# (../sourcegit) | Swift (here) |
|---|---|
| `src/Commands/*.cs` (git invocations + parsing) | `Sources/GitCore/` |
| `src/Models/*.cs` | `Sources/GitCore/Models.swift` |
| `src/ViewModels/*.cs` | `Sources/CairnMac/` (`@Observable` models) |
| `src/Views/*.axaml(.cs)` | `Sources/CairnMac/` (SwiftUI views) |
| `src/Native/MacOS.cs` | macOS-only bits |
| `src/Resources/Locales/` | not ported yet |

## Build & test

- `swift build`, `swift test` (swift-testing)
- `./build.sh` builds Cairn and installs it in `~/Applications` (`./bundle.sh` only writes `build/Cairn.app`). Agents: load `tools/isolated-env.sh` first, see `CLAUDE.md`
- `tools/bench-ui.sh` times the UI on a large repository, `tools/bench-soak.sh` what makes it slower over a day; results in `docs/performance-runtime.md`

## Ported so far

- Open repo, branch sidebar, commit history (`QueryCommits.cs`), changed files of a commit.
- S-001: Welcome page & recent repositories persisted under Application Support (`RecentRepositories.swift`, `WelcomeView.swift`).
- S-002: Local Changes page (Unstaged/Staged lists), `git status --porcelain` parser, FSEvents watcher (`LocalChanges.swift`, `RepoWatcher.swift`, `LocalChangesView.swift`).
- S-003: Text diff parser & viewer (Unified & Side-by-Side, whitespace toggle, binary & too-large placeholders) (`TextDiff.swift`, `DiffView.swift`).
- S-004: Stage/Unstage selected & all files via `--pathspec-from-file`, keyboard/double-click/VoiceOver actions (`Staging.swift`, `LocalChangesView.swift`).
- S-005: Commit staged changes via `commit --file`, Amend, ConfirmEmptyCommit dialog, subject length guide (`CommitCommand.swift`, `LocalChangesView.swift`).
- S-006: Discard changes confirmation sheet and `restore`/`clean` commands (`DiscardCommand.swift`, `DiscardSheet.swift`).
- S-007: Fetch sheet with progress/cancellation, quick-fetch (Option-click), remote list and ahead/behind badges (`FetchCommand.swift`, `FetchSheet.swift`).
- S-008: Pull sheet with merge/rebase, stash-and-reapply/discard local changes, and conflict handling (`PullCommand.swift`, `PullSheet.swift`).
- S-009: Push sheet with upstream pre-fill, tags, force-with-lease, and non-fast-forward pull prompt (`PushCommand.swift`, `PushSheet.swift`).
- S-010: `GIT_ASKPASS` / `SSH_ASKPASS` modal credential helper and `GIT_TERMINAL_PROMPT=0` (`Askpass.swift`, `AskpassRunner.swift`).
- M2 (S-011–S-022) and M3 (S-023–S-030): see `docs/STORIES.md`.
- S-031: Repository tabs in one window, restored on restart (`LauncherModel.swift`, `RepoTabBar.swift`, `TabSession.swift`).
- S-032: ⌘K command palette (`CommandPaletteView.swift`, `GitCore/CommandPalette.swift`). Blame, File History, Compare and Merge pick their target in a second list, as in C#. Unlike C#, search is fuzzy like VS Code (`PaletteFilter.fuzzyMatch`): letters in order, the first at a word start unless they run together, matched letters in bold; the section with the best match comes first and Open File always last. Most Repository and View menu commands are palette actions too (`CommandPaletteView+MenuActions.swift`).
- S-033: Blame sheet (`GitCore/Blame.swift`, `BlameSheet.swift`).
- S-034: File and folder history (`GitCore/FileHistory.swift`, `FileHistorySheet.swift`).
- S-035: Compare two revisions or a revision and the working tree (`GitCore/CompareRevisions.swift`, `CompareSheet.swift`).
- S-036: Browse files at a revision (`GitCore/RevisionFiles.swift`, `RevisionFilesView.swift`, `SyntaxHighlighter.swift`).
- S-037: Image diff, side by side / swipe / blend (`GitCore/ImageDiff.swift`, `ImageDiffView.swift`).
- S-038: Menu commands and shortcuts matching the C# hotkey list (`CairnMacApp.swift`).
- S-039: Clone sheet with live git output (`GitCore/CloneCommand.swift`, `CloneSheet.swift`).
- S-040: Init a repository when opening a plain folder (`GitCore/InitCommand.swift`, `InitSheet.swift`).
- S-041: Welcome page groups, drag into group, rename, scan folder (`GitCore/RepositoryGroups.swift`, `RepoModel+Groups.swift`, `WelcomeView.swift`).
- S-042: Preferences: theme, editor font, git identity, clone folder, merge tool, terminal, editor (`GitCore/Preferences.swift`, `AppSettings.swift`, `SettingsView.swift`).
- S-043: Open the repository in Finder, terminal or editor, ⌃` (`AppSettings.swift`, `ContentView.swift`).
- S-044: Repository settings: local identity, GPG, proxy, prune, issue tracker rules, commit templates (`GitCore/RepositoryConfig.swift`, `RepositorySettingsView.swift`).
- S-045: Submodules: list with status, add, update, open as tab, remove (`GitCore/Submodules.swift`, `SubmoduleSheets.swift`, `SidebarView.swift`).
- S-046: Worktrees: list, add, open as tab, lock, remove, prune (`GitCore/Worktrees.swift`, `WorktreeSheets.swift`, `RepoModel+Modules.swift`).
- S-047: Command log of every git process with args, duration, exit code and output (`GitCore/CommandLog.swift`, `CommandLogSheet.swift`).
- S-047a–S-047b: Repository cleanup (`GCCommand.swift`, `CleanupSheet.swift`) and Trust repository (`SafeDirectoryCommand.swift`, `TrustRepositorySheet.swift`).
- M6 (S-048–S-057): Context menus everywhere, folder & staging drag-and-drop, `.gitignore` & assume-unchanged (`IgnoreAndAssumeUnchanged.swift`, `IgnoreSheets.swift`), patches & archives (`PatchArchiveCommand.swift`, `PatchArchiveSheets.swift`), Git LFS (`LFSCommand.swift`, `LFSSheets.swift`), Git Flow (`GitFlowCommand.swift`, `GitFlowSheets.swift`), Custom Actions (`CustomActions.swift`, `CustomActionSheets.swift`), Statistics (`StatisticsCommand.swift`, `StatisticsSheet.swift`), Bisect (`BisectCommand.swift`, `HistoryView.swift`), Conventional commit builder (`ConventionalCommit.swift`, `ConventionalCommitSheet.swift`).
- SourceGit parity pass: aligned `WordDiff`, `CommitSignature`, `FileChangeTree`, `CommitSearch`, `HistoryFilter`, `TextDiff` (LFS pointer diff, `ignoreCRAtEOL`, SHA-only cache), `AvatarResolver`/`AvatarStore`, `CommandPalette`, and `WorkspaceStore` against `../sourcegit/src/` (`SourceGitParityTests.swift`). Remaining feature-level parity follow-ups are tracked as `S-059` and `S-063` in `docs/STORIES.md`.
- S-064: Commit detail pane: single header, two-column Info with line totals and parent subjects, side-by-side Files with line numbers, hunk and changed-file navigation (`CommitDetailView.swift`, `RevisionFilesView.swift`, `DiffView.swift`, `GitCore/DiffStat.swift`).
- Submodules follow checkout, pull, merge and hard reset (`Submodules.followParent`). Unlike C#, one the user already moved is left alone, and soft or mixed resets do not touch them.
- Bug-fix pass against v2026.25 (2026-12-16): byte-exact hunks and line parsing (`GitCore/Lines.swift`), literal pathspecs, conflict-aware staging, rebase messages that survive a stop, worktree git dirs. See `docs/FIXLOG.md` and `docs/architecture-review-2026-12-16.md`.
- M7 (S-065–S-070): Amend lists the whole commit in Staged (`GitCore/AmendedChanges.swift`; `LocalChange.amendParent` is what the staged side is compared with), commit signing on or off per repository, an SSH key per remote, `--force-if-includes` when git can judge it (`PushCommand.canForceIfIncludes`), and overwriting a local branch from the checkout sheet with a warning for lost commits.
- S-071: Pull and Push counts, fetch state and a new-commits dot in the toolbar (`GitCore/RemoteHeads.swift`, `RepoModel+AutoFetch.swift`, `ContentView.swift`). Unlike C#, the default is to only check with `git ls-remote`; fetching in the background is a setting. Neither asks for a password, and both leave out remotes with SourceGit’s `remote.<name>.disableautofetch`.
- S-072: The Fetch sheet can be skipped with options saved per repository (`FetchOptions`, `RepoUIState.savedFetch`). Not in C#.
- M8 S-073: conflict editor in the app (`GitCore/ConflictEditor.swift`, `ConflictEditorSheet.swift`, `ConflictPaneView.swift`). Unlike C#, it works on bytes (text that is not UTF-8 and a byte order mark survive), keeps a missing newline at the end, ignores longer marker lines, refuses broken or ambiguous markers, and does not save over a file that changed on disk. It also takes single lines from either side, not only whole sides. Go to Line and the minimap are not ported.
- S-062: history filters share one mode, follow renames, deletions and checkouts, and say when they match nothing; Focus on Current Branch, lost commits, first parent only, decorated only and commit order (`GitCore/HistoryFilter.swift`, `HistoryFilterBar.swift`).
- S-061: merged status of search matches, author and file path suggestions (`GitCore/CommitSearch.swift`, `CommitSearchBar.swift`, `CommitSearchSuggestionList.swift`).
- S-074: Repository settings are pages of the Settings window, for any known repository (`RepositorySettingsModel.swift`, `RepositorySettingsView.swift`). C# has a dialog for the open one.
- S-075: Search in the Settings sidebar with a highlight on the found setting (`SettingsSearch.swift`); a new setting needs a `SettingsItem` case and `.settingsItem(…)` on its row. Not in C#.
- M9 S-076: sign off, skip hooks and reset author (`CommitCommand.swift`, `AmendOptions`, `RepoUIState`, `CommitBox.swift`).
- M9 S-077: new branch from a stash (`BranchFromStashSheet.swift`).
- M9 S-060 (LFS part): old and new object of a Git LFS file in the diff pane (`LFSDiffView.swift`).
- M9 S-078: more, fewer or all lines around changes (`GitCore/DiffContext.swift`, `DiffView.swift`). `TextDiff.separatingHunks` keeps hunks the same at every context size.
- M9 S-079: several commits selected in History: cherry-pick, merge, squash, patches, copy (`GitCore/CommitSelection.swift`, `RepoModel+CommitSelection.swift`, `CommitBatchViews.swift`). `selectedCommit` is still the one commit the detail pane and the graph follow.
- M9 S-080: the last 10 commit messages per repository (`RepoUIState.recentCommitMessages`, `CommitBox.swift`). `CommitEditorLocator` puts text in the editor so that it can be undone; setting `commitMessage` cannot.
- M9 S-081: branches and tags that contain a commit (`ContainingRefs` in `GitCore/CommitDetail.swift`, `ContainingRefsView.swift`).
- M10 S-082: a History row shows up to three branches and tags, then "+N" with a list of all of them (`RefListView.swift`). C# draws every one of them.
- M10 S-083–S-085: About, Report a Bug and updates. Sparkle replaces C#’s `SelfUpdate` (`AboutSettings.swift`, `AppUpdater.swift`, `GitCore/AppInfo.swift`, `tools/release.sh`). Nightly builds of `develop` are a second feed, chosen in Settings > About (`tools/release.sh --nightly`, `GitCore/SettingsBackup.swift`); they have a starry sky in the icon and toolbar (`UI/NightSky.swift`).
- Stash conflicts: when putting a stash back conflicts (Stash and Reapply, or a pop), the checkout or pull still counts as done. Local Changes names the stash, calls the sides Branch and Your Changes, and offers Cancel Reapply (the stash's files go back to HEAD, the stash is kept) and Drop Stash once resolved (`GitCore/StashConflict.swift`, `RepoModel+StashConflict.swift`). Git marks nothing for this, so the stash is found by its copy in stage 3 and remembered in `RepoUIState.stashConflict` until it is dropped or HEAD moves. C# only shows git's "Index was not unstashed."
- App icon colors in Settings > Appearance; the Dock icon follows the macOS icon style, not Cairn's theme (`GitCore/DockIconLook.swift`, `AppIconStyle.swift`, `tools/make_icon_variants.sh`). Not in C#.
- View > Zoom In / Zoom Out / Actual Size (⌘= ⌘- ⌘0) scale fonts and layout tokens, 80–150 % (`UI/Zoom.swift`, `AppPreferences.uiZoom`). Not in C#.
- Shortcuts on =, [ and ` follow the keyboard layout, so the menus show the keys to press: on Italian ⌘+, ⌥⌘È and ⌃⌥\ (`UI/KeyLayout.swift`). Not in C#.
- M10 S-090: Local Changes and the commit detail pane share headers, filter field, file rows and list width (`UI/FilePaneKit.swift`, `GitCore/FileTitle.swift`). UI only. Not in C#.
- S-091: the welcome list shows branch and last opened, a Recent section, A→Z order, and worktrees under their repository (`GitCore/RepositoryHead.swift`, `WelcomeView.swift`). Not in C#.
- With no repository open, Cairn shows a separate Welcome window, like Xcode's: app icon, name, version, Open Repository… and Clone Repository… (plus Scan Folder… while the list is empty), then the filter, Organize and the same list card as the New Tab sheet; a click on a row opens it. It has a fixed size and only a close button, so tiling window managers such as AeroSpace float it (they decide when a window appears). Opening a repository opens the main window and closes this one, and the reverse when the last tab closes (`LauncherModel.watchWindows`, the `welcome` scene in `CairnMacApp.swift`, `WelcomeView.hero`). Not in C#.
- S-060: File History diffs a renamed version blob to blob (`<sha>:<path>`) and compares two selected versions, with Swap (`DiffTarget.fileVersions`, `FileHistory.diffTarget`, `FileHistorySheet.swift`).
- S-093a: ⌘T and + open a New Tab sheet over the repository instead of an empty welcome tab; the welcome page stays when no tab is open (`NewTabSheet.swift`, `LauncherModel.requestNewTab`). C# adds a Welcome tab.
- S-110: Statistics is a sidebar page with summary tiles, an activity heatmap, commit times, authors with their own numbers, and hotspots from `git log --numstat` (`GitCore/StatisticsDetail.swift`, `StatisticsView.swift`, `StatisticsParts.swift`). C# has a dialog with the chart and author list.
- S-093: Recover Lost Work. Before a command that removes work, `Git.runCapture` saves a copy in a hidden bare repository per repository under Application Support that borrows the repository's objects and packs what its branches do not keep, so gc cannot break it. Gitignored files and files over 50 MB are left out. The action waits for the copy: ~1 s on a 40k-file repository, a few seconds with thousands of changes (`docs/performance-runtime.md`) (`GitCore/Recovery.swift`, `RecoverySheet.swift`, `RepoModel+Recovery.swift`). Not in C#.
- S-111: Settings > Keyboard Shortcuts lists every shortcut, found by Settings search; menus and views read their keys from the same table, so a new shortcut needs a `Shortcut` case (`KeyboardShortcuts.swift`). C# has a fixed Hotkeys window.
- S-112: the menu of a commit starts with a submenu for each of its branches and tags, as in C#, and Copy has their names. Unlike C#, it stops after five and opens the "+N" list, and a badge has the menu of its branch or tag. The sidebar and History share `BranchMenu` and `TagMenu` (`RefMenus.swift`).
- S-113: Fast Actions, keys for the selected stash, branch, tag, remote, commit or file (`FastActions.swift`; the keys are in `KeyboardShortcuts.swift`). Put `.onShortcut` on the list itself, not around a filter field. Unlike C#, Space is Quick Look and only ↩ stages; ⌥⌘C copies the full path; ↩ applies a stash or checks out a branch, ⇧↩ pops. Buttons of a sheet take their key and tooltip from `.sheetKey`: ↩ confirms, ⌘↩ a red button, esc cancels. A selected remote has no page of its own, so views ask `RepoModel.page`, not `sidebarSelection`, what the main area shows.
- S-121: hosting accounts: `accounts.json` is private and never overwritten when it cannot be read; all tokens are in one Keychain item, each only for the host it was saved for (`GitCore/HostingAccount.swift`, `GitCore/HostingTokens.swift`, `AccountsSettings.swift`). Not in C#.
- S-123, S-114, S-115: the account that matches an HTTPS remote signs in for fetch, pull, push, clone, submodules and Git LFS. Every command that talks to a remote runs in `RemoteCommand.signedIn`, which gives git Cairn itself as credential helper for that host; a new one must too (`GitCore/AccountSignIn.swift`, `GitCore/AccountConnectionTest.swift`, `AccountPrompts.swift`). Not in C#.
- S-122: the end of a token, typed or read from GitHub and GitLab, with a warning from 7 days before; background checks pause for an address that refused the token (`GitCore/TokenExpiry.swift`). The account sheet shows which permissions a token has: from the scopes of a classic GitHub or GitLab token, and by reading a private repository with a fine-grained GitHub token; writing is never tried (`GitCore/AccountConnectionTest.swift`). Not in C#.
- S-118, S-119: the Clone sheet lists the repositories of a GitHub or Azure DevOps account (`GitCore/AccountRepositories.swift`, `CloneRepositoryList.swift`). Not in C#.
- S-117: a commit gets the name and email of the repository's account when the repository has none of its own. `Git` adds them with `-c` to every command that commits; a new such command must be in `CommitIdentity.isNeeded` (`GitCore/CommitIdentity.swift`). Not in C#.
- S-096: Create Pull Request… fills in the target branch, and a push that creates a branch offers it (`GitCore/PullRequests/PullRequestPage.swift`, `GitHostingService.createPullRequestURL`). C# has the source branch only.
- S-097: the sidebar lists the pull requests of a GitHub repository, with badges on branches and in History. `PullRequestList` decides what to show and when to ask again; `RepoModel+PullRequests.swift` runs it from a task of the window, never on a timer and not while Background Fetch is off. A command that changes a remote calls `pullRequestsChanged()`. Not in C#. A server name that exists only in `~/.ssh/config` is translated by `SSHAlias` when the remotes load.
- S-098: a pull request opens as a page (`CairnMac/PullRequests/`). `PullRequestDetail.load` in GitCore asks for everything and puts the conversation in order; `PullRequestPageModel` holds the page and sends changes. `GitCore/Markdown.swift` reads Markdown for `MarkdownText`. Its texts are `LinkedText`, an AppKit text view, so that links show the hand and wrapped lines have more room. Pictures load only from the host's own servers, without the token. Not in C#.
- S-100: the Commits and Files tabs of that page (`PullRequestChangesViews.swift`). `PullRequestChanges` in GitCore fetches the pull request into `refs/cairn/pr/<number>/head` and `/base`, so no branch moves, and compares from the merge base; `PullRequestFiles` has the files of all changes, one commit or since the last review. Viewed files are kept in `RepoUIState` with their blob and also marked on GitHub. `UI/ChangedFilesPane.swift` is the file list with its diff, shared with the Changes tab of a commit. Not in C#.
- S-099: Create Pull Request… opens `CreatePullRequestSheet.swift` where Cairn has a provider, else the browser (S-096). `GitCore/PullRequests/PullRequestDraft.swift` has the rules: `PullRequestRoute` finds the source, the target repository and the name to push to (a branch that tracks `origin/main` under another name is never pushed there), `PullRequestDraft` what is not pushed yet, the text and the templates. The user's text stays in `RepoUIState` until the pull request is there. C# opens the browser.
- S-107: the same pages for Azure DevOps (`GitCore/PullRequests/AzureDevOpsPullRequests.swift`). `PullRequest.User.login` is the id of a person there, so views show `shownName`. The conversation is put together from pushes and system threads, blockers and checks come from the policies of the target branch, and the source is fetched by its commit, because the server has no ref for it. Not in C#.
- S-104: Check Out (`CheckoutPullRequestSheet.swift`; the rules are in `GitCore/PullRequests/PullRequestCheckout.swift`). `prepare` fetches and moves nothing of the user's; the sheet opens only when there is something to choose or tell. A fork becomes the remote of its owner, which fetches only that branch, and the local branch is `pr/<number>-<branch>`; `PullRequests.source` goes past such a branch, so that the sidebar stays with the original repository. Not in C#.
- S-103: Merge… opens `MergePullRequestSheet.swift`; what blocks a merge, and which local branches come next, is in `GitCore/PullRequests/PullRequestMerge.swift`. Exactly the commit shown when the sheet opened is merged. Not in C#.
- S-102: `DiffView` takes `DiffLineComments` (what is between the lines; it knows nothing of pull requests), made in `PullRequestLineComments.swift`. `GitCore/PullRequests/PendingComment.swift` has the rules: which lines take a comment, and where a comment is after a new commit. Pending comments stay in `RepoUIState` until the review is sent; one whose lines changed goes into its text. Not in C#.
- S-101: Review… sends a verdict with a summary (`PullRequestReviewPopover.swift`; the rules are in `GitCore/PullRequests/PullRequestReview.swift`). `PullRequestPageModel.seen` is the commit the review is for: the first one shown, until the user chooses Review New Changes. Not in C#.
- S-095: the pull requests of a repository, GitHub first: `PullRequests.provider` finds the repository and its account, `GitHubPullRequests` talks to the API (`GitCore/PullRequests/`). Not in C#.

Backlog of what is left: `docs/STORIES.md` (M1–M9 + SourceGit Parity Follow-ups S-059 and S-063). Terms: `docs/GLOSSARY.md`.
