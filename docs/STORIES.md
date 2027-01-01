# User stories

Backlog for Cairn. A story that brings over a SourceGit feature names its C# files (`Ref:`), relative to `../sourcegit/src` (v2026.25). Keep the same git arguments and output parsing as the C# command.
There are no reference screenshots yet, so `Screens:` names the snapshot page that will show the story.

Already done (before this backlog): open a repo, branch sidebar, commit history list, changed files of a commit.

## M1 Daily commit loop

Goal: use the app instead of the terminal for a normal day of edit, stage, commit, pull, push.

### S-001 Reopen recent repositories
As the user, I see the repos I opened before on the welcome page and open one with a click.
Ref: ViewModels/Welcome.cs, ViewModels/Preferences.cs (RepositoryNode), Views/Welcome.axaml
Screens: welcome
Acceptance:
- [unit] Opened repo paths survive a restart (saved under Application Support).
- [snap] Welcome page lists recent repos with name and path; empty state offers "Open Repository…".
- [unit] A path that no longer exists is shown as missing, not removed silently.
UX:
- Flow: launch with no open Repository, or Command-Shift-O, File > Open Repository… -> click a row or pick a folder -> Repository opens in the window
- Surface: welcome page in the main window (a place people come back to)
- States: empty "No Repositories" with "Open Repository…" and "Clone Repository…" buttons; missing path greyed with "Folder not found" and "Remove from List"; long paths truncate in the middle with full path in tooltip
- Words: "Open Repository…", "Remove from List", "Show in Finder"
- Access: arrow keys move selection, Return opens; VoiceOver reads name then path
Status: done

### S-002 See local changes
As the user, I open the Local Changes page and see unstaged and staged files with their status.
Ref: Commands/QueryLocalChanges.cs, ViewModels/WorkingCopy.cs, Views/WorkingCopy.axaml
Screens: working-copy
Acceptance:
- [unit] Parser handles modified, added, deleted, renamed, copied, untracked and conflicted entries from `git status --porcelain`.
- [snap] Two lists, Unstaged and Staged, each with a count; clean tree shows an empty state.
- [self] List refreshes within a second after a file changes on disk (FSEvents watcher, as `Models/Watcher.cs`).
UX:
- Flow: sidebar "Local Changes" (Command-1), or select the top row "Local Changes" in History -> two lists show -> select a file to see its Diff
- Surface: sidebar page (a place people come back to)
- States: clean "No Local Changes" text, no buttons; list of 5,000 files scrolls smoothly; conflicted files show a warning icon and the word "Conflict"
- Words: section headers "Unstaged (3)", "Staged (1)"; status shown as letter badge plus tooltip "Modified", "Added", "Deleted", "Renamed", "Untracked", "Conflict"
- Access: status never color-only (letter badge); Tab moves between the two lists
Status: done

### S-003 Show a text diff
As the user, I select a changed file (working copy or commit) and read its diff.
Ref: Commands/Diff.cs, Models/DiffResult.cs, ViewModels/DiffContext.cs, Views/TextDiffView.axaml
Depends: S-002
Screens: diff-unified, diff-side-by-side
Acceptance:
- [unit] Diff parser yields hunks with old/new line numbers, added/deleted/context lines, and "no newline at end" markers.
- [snap] Unified view with line numbers and red/green backgrounds, light and dark.
- [snap] Side-by-side toggle keeps both columns scrolled together.
- [snap] Binary and too-large files show a placeholder instead of text.
UX:
- Flow: select a file in Local Changes or a Commit -> Diff shows on the right -> toolbar toggle switches Unified / Side by Side
- Surface: inline detail pane beside the file list (shows details of the selection)
- States: no selection "Select a file to view its changes"; binary "Binary file, 12 KB → 14 KB"; too large "Diff is too large to show" with "Show Anyway"; loading only after 0.5 s
- Words: toggle tooltip "Show changes side by side", "Show whitespace changes"
- Access: added/deleted lines also marked with +/- gutter, not color alone; monospaced text respects font size setting
Status: done

### S-004 Stage and unstage files
As the user, I stage or unstage selected files with a button, double-click, or the Space key.
Ref: Commands/Add.cs, Commands/Restore.cs, Commands/UpdateIndexInfo.cs, ViewModels/WorkingCopy.cs
Depends: S-002
Screens: working-copy
Acceptance:
- [unit] Stage uses `add --pathspec-from-file`, unstage uses `restore --staged` (same args as C#).
- [self] "Stage All" / "Unstage All" move every file between lists.
- [self] Selection moves to the next file after staging.
UX:
- Flow: select files -> Space, double-click, or "Stage" button in the list header -> file moves to Staged, selection moves to the next Unstaged file; same for Unstage. Command-Z not offered (git index change is cheap to redo by hand)
- Surface: inline (changes state of rows already on screen)
- States: error from git shown inline above the list with the git message
- Words: "Stage", "Stage All", "Unstage", "Unstage All"; icon-button tooltips "Stage selected files (Space)", "Stage all changes (⌘⇧S)"
- Access: whole flow keyboard-only; VoiceOver action "Stage" on each row
Status: done

### S-005 Commit staged changes
As the user, I type a message and press Command-Return to commit.
Ref: Commands/Commit.cs, Views/CommitMessageToolBox.axaml, ViewModels/WorkingCopy.cs
Depends: S-004
Screens: working-copy
Acceptance:
- [unit] Message is passed via a file (`commit --file`), multi-line messages kept verbatim.
- [self] Commit with nothing staged asks to stage all or cancel (ConfirmEmptyCommit).
- [self] "Amend" checkbox loads the last message and uses `--amend`.
- [snap] Message box shows subject length guide.
UX:
- Flow: focus message box (Command-L) -> type subject, blank line, body -> Command-Return or "Commit" -> message clears, Staged empties, History shows the new Commit at top
- Surface: inline message box at the bottom of Local Changes (repeated input beside the work)
- States: nothing staged -> confirmation dialog "No Staged Changes" with "Stage All and Commit", "Cancel"; empty message -> inline "Enter a commit message." under the box; subject over 72 chars shows a counter in orange plus a number
- Words: "Commit", checkbox "Amend", placeholder "Commit message", tooltip "Commit staged changes (⌘↩)"
- Access: Command-Return commits from inside the text box; VoiceOver "Commit message, text field"
Status: done

### S-006 Discard changes
As the user, I discard changes of selected files after a confirmation.
Ref: Commands/Discard.cs, ViewModels/Discard.cs, Views/Discard.axaml
Depends: S-002
Screens: discard-sheet
Acceptance:
- [unit] Tracked files are restored, untracked files removed, same args as C#.
- [snap] Confirmation sheet names how many files will be lost.
UX:
- Flow: select files -> context menu "Discard Changes…" or Command-Delete -> confirmation dialog -> "Discard" -> files leave the list
- Surface: confirmation dialog (destroys data, cannot be undone)
- States: dialog lists up to 10 file names then "and 12 more"
- Words: title "Discard Changes to 3 Files?", message "You can't undo this action.", buttons "Discard" (destructive) and "Cancel"
- Access: Escape cancels; default button is Cancel, not Discard
Status: done

### S-007 Fetch
As the user, I press Fetch in the toolbar and remote branches update.
Ref: Commands/Fetch.cs, ViewModels/Fetch.cs, Views/Fetch.axaml
Screens: fetch-sheet, toolbar
Acceptance:
- [unit] Args `fetch --progress --verbose <remote>`; "all remotes", "--prune" and "--no-tags" options.
- [snap] Running state shows progress output from git.
- [self] Ahead/behind counts on branches update after fetch.
UX:
- Flow: toolbar Fetch or Command-Shift-F (Option-click fetches with defaults, no sheet) -> sheet with Remote picker -> Return runs -> progress in sheet -> sheet closes, Ahead/Behind update
- Surface: sheet (short task that must finish or cancel)
- States: running shows last git output line and "Cancel"; error shown in the sheet with git's message, sheet stays open
- Words: title "Fetch Remote Changes", "Fetch all remotes", "Prune deleted remote branches", "Don't fetch tags", button "Fetch"; tooltip "Fetch changes from remotes (⌘⇧F)"
- Access: Return confirms, Escape cancels
Status: done

### S-008 Pull
As the user, I pull the current branch from its upstream.
Ref: Commands/Pull.cs, ViewModels/Pull.cs, Views/Pull.axaml, Views/DealWithLocalChangesMethod.axaml
Depends: S-007
Screens: pull-sheet
Acceptance:
- [unit] Merge or rebase option builds the same args as C#.
- [self] With local changes, user picks stash-and-reapply or discard before pulling.
UX:
- Flow: toolbar Pull or Command-Shift-L -> sheet pre-filled with Upstream -> Return -> progress -> sheet closes, History reloads
- Surface: sheet
- States: no Upstream -> inline "This branch has no upstream." with Remote branch picker; Local Changes present -> radio "Stash and Reapply" / "Discard"; conflict -> sheet closes and Local Changes shows the conflict banner
- Words: title "Pull", "Remote", "Into", "Use rebase instead of merge", button "Pull"; tooltip "Pull changes from upstream (⌘⇧L)"
- Access: Return confirms, Escape cancels
Status: done

### S-009 Push
As the user, I push the current branch, setting upstream when it has none.
Ref: Commands/Push.cs, ViewModels/Push.cs, Views/Push.axaml
Screens: push-sheet
Acceptance:
- [unit] Args for set-upstream, force-with-lease and push-tags match C#.
- [self] Branch with no upstream pre-fills `origin/<same-name>`.
UX:
- Flow: toolbar Push or Command-Shift-P -> sheet with Remote branch pre-filled -> Return -> progress -> sheet closes, Ahead badge clears
- Surface: sheet
- States: rejected (non-fast-forward) -> inline "Remote has commits you don't have. Pull first, or force push." with "Pull…" button
- Words: title "Push", "Local Branch", "Remote", "Remote Branch", "Set as upstream", "Push all tags", "Force push (with lease)", button "Push"; tooltip "Push commits to remote (⌘⇧P)"
- Access: force push checkbox also labeled, never color-only warning
Status: done

### S-010 Credentials for remote operations
As the user, I type a password or SSH passphrase when git asks for one.
Ref: Views/Askpass.axaml, App.axaml.cs (askpass mode), Commands/Command.cs (GIT_ASKPASS env)
Depends: S-007
Screens: askpass
Acceptance:
- [self] App binary works as `GIT_ASKPASS` / `SSH_ASKPASS` helper and shows a secure field.
- [manual] HTTPS push to a private repo prompts once and succeeds.
- [unit] `GIT_TERMINAL_PROMPT=0` is set so git never hangs waiting on a TTY.
UX:
- Flow: git asks -> modal panel names the host and what is asked -> type, Return -> operation continues; Escape cancels the git operation
- Surface: alert-style panel (problem people must act on right now; runs from a git child process)
- States: wrong password -> git error shown in the originating sheet, not the panel
- Words: title "Credentials Required", message "Enter the password for git@github.com", "Enter passphrase for key ~/.ssh/id_ed25519", buttons "Continue" and "Cancel"
- Access: secure field has focus; VoiceOver reads the host
Status: done

## M2 Branches and history

Goal: browse history like the C# app and do every branch operation without the terminal.

### S-011 Commit graph lanes
As the user, I see colored graph lanes beside the commit list.
Ref: Models/CommitGraph.cs, Views/Histories.axaml (CommitGraph control)
Screens: history
Acceptance:
- [unit] Lane layout for merges and branch-outs matches C# output on a fixture repo.
- [snap] Lanes draw in light and dark; HEAD commit highlighted.
- [self] Scrolling 2000 commits stays smooth (draw only visible rows).
UX:
- Flow: open History (⌘2) or pick a Branch in sidebar -> colored Graph lanes draw beside each Commit row and scroll smoothly with the list -> click or use arrow keys to select a Commit
- Surface: inline column inside the History list (shows structure beside the selection)
- States: empty "No Commits"; linear history shows one lane; merge commits show a filled dot with a `+` mark; HEAD commit shows a double-ring dot and bold subject; 2,000 commits render only visible rows
- Words: column headers "Subject", "Author", "Date", "SHA"
- Access: HEAD (double-ring) and Merge (`+`) use distinct shapes, never color alone; arrow keys move selection; VoiceOver reads HEAD/merge state with subject and refs
Status: done

### S-012 Commit details
As the user, I select a commit and see author, committer, dates, parents, refs and full message.
Ref: Commands/QuerySingleCommit.cs, Commands/QueryCommitFullMessage.cs, ViewModels/CommitDetail.cs, Views/CommitBaseInfo.axaml
Depends: S-003
Screens: commit-detail
Acceptance:
- [snap] Info tab plus Changes tab with the S-003 diff.
- [self] Clicking a parent SHA selects that commit.
- [unit] Issue tracker links in message become clickable (Commands/IssueTracker.cs).
UX:
- Flow: select a Commit in History -> detail pane shows Info and Changes tabs -> Info lists Author, Committer, dates, SHA, clickable Parents, Refs, and full message -> click a Parent SHA to select that Commit -> switch to Changes for files and Diff
- Surface: detail pane beside History with segmented Info / Changes tabs (shows details of the selection while people keep browsing)
- States: no selection "No Commit Selected"; matching Author and Committer hides duplicate Committer block; issue tracker patterns from local config or `.issuetracker` render as clickable links
- Words: tabs "Info", "Changes", labels "Author", "Committer", "SHA", "Parents", "Refs", "Message", tooltip "Copy commit SHA"
- Access: parent SHAs are buttons with VoiceOver "Select parent commit <shortSHA>"; message text is selectable; links open in the default browser
Status: done

### S-013 Checkout a branch
As the user, I double-click a local branch in the sidebar to check it out.
Ref: Commands/Checkout.cs, ViewModels/Checkout.cs
Screens: sidebar
Acceptance:
- [self] Current branch marker moves; history reloads.
- [self] Local changes prompt stash / discard / cancel, like S-008.
- [self] Checking out a remote branch offers to create a tracking local branch.
UX:
- Flow: double-click a Branch in the sidebar or choose Context Menu > Checkout -> clean local branch checks out immediately; local changes or remote branch opens Checkout sheet -> Return checks out -> current branch marker moves and History reloads
- Surface: inline action for clean local branch; sheet when Local Changes exist or checking out a remote Branch (short task that must finish or cancel)
- States: local changes offer radio choices "Leave Changes", "Stash and Reapply", "Discard"; remote branch pre-fills local tracking branch name; git error stays inline in sheet
- Words: title "Checkout Branch", "Local Branch", "Tracking", "Local Changes", buttons "Checkout" and "Cancel"
- Access: Return confirms, Escape cancels; context menu "Checkout" / "Checkout…" works keyboard-only; current branch shown with checkmark icon and bold label
Status: done

### S-014 Create a branch
As the user, I create a branch from HEAD or a selected commit and optionally check it out.
Ref: Commands/Branch.cs, ViewModels/CreateBranch.cs, Views/CreateBranch.axaml
Screens: create-branch-sheet
Acceptance:
- [unit] Name validation rejects invalid ref names (same regex as C#).
- [snap] Sheet shows the base (branch, commit or tag).
UX:
- Flow: Repository > New Branch… (⌘⇧N), sidebar branch context menu "New Branch…", or commit context menu "Create Branch…" -> sheet shows Based On and Name -> Return creates (and optionally checks out) Branch -> sidebar and History reload
- Surface: sheet (short task that must finish or cancel)
- States: invalid or duplicate branch name shows inline hint and disables Create unless Overwrite is enabled; Local Changes radio appears when Checkout is on and working copy is dirty
- Words: title "Create Branch", "Based On", "Name", "Checkout after creating", "Overwrite existing branch", buttons "Create" and "Cancel"
- Access: Return confirms, Escape cancels; menu bar shortcut ⌘⇧N; validation error announced inline
Status: done

### S-015 Rename and delete branches
As the user, I rename or delete a branch from its context menu.
Ref: ViewModels/RenameBranch.cs, ViewModels/DeleteBranch.cs, ViewModels/DeleteMultipleBranches.cs
Screens: delete-branch-sheet
Acceptance:
- [self] Delete of an unmerged branch asks to force.
- [self] Option to also delete the remote tracking branch.
- [self] Multi-select deletes several branches at once.
UX:
- Flow: right-click a Branch in the sidebar -> "Rename…" opens Rename Branch sheet, "Delete…" opens Delete Branch sheet, "Delete Multiple Branches…" opens multi-select delete sheet -> confirm -> sidebar and History update
- Surface: sheet (short task / destructive action that must finish or cancel)
- States: unmerged branch error offers inline "Force Delete" button; local branch with remote upstream offers "Also delete remote tracking branch"; multi-select lists all deletable branches with checkboxes and disables Delete until at least one is checked
- Words: titles "Rename Branch", "Delete Branch", "Delete Multiple Branches", "Force delete", "Also delete remote tracking branch", buttons "Rename", "Delete" (destructive), "Cancel"
- Access: Cancel is default on Delete sheets; Escape cancels; VoiceOver announces branch count and unmerged warning
Status: done

### S-016 Branch tree with remotes and ahead/behind
As the user, I see local and remote branches as folders (`feature/x`) with ahead/behind badges.
Ref: ViewModels/BranchTreeNode.cs, Commands/QueryBranches.cs, Commands/QueryTrackStatus.cs, Views/BranchTree.axaml
Screens: sidebar
Acceptance:
- [unit] `feature/a`, `feature/b` group under a `feature` folder.
- [snap] Ahead ↑ / behind ↓ counts next to tracking branches.
- [unit] Folder expand state survives a restart.
UX:
- Flow: open Repository -> sidebar Local and Remote sections group slash-separated branches into expandable folders and group remote branches under each Remote -> toggle folders (persisted per Repository across restarts)
- Surface: hierarchical sidebar tree (`DisclosureGroup` rows inside the sidebar)
- States: folders sort before leaf branches with branch count; folder containing the current branch expands automatically; upstream gone shows muted warning badge; expanded state persists per repo
- Words: sections "Local", "Remote", badges "↑N" / "↓N" with tooltip "N ahead / M behind upstream"
- Access: folders toggle via keyboard arrows/Return; ahead/behind badges expose VoiceOver labels
Status: done

### S-017 Tags
As the user, I see tags in the sidebar, create a tag on a commit, push and delete it.
Ref: Commands/Tag.cs, Commands/QueryTags.cs, ViewModels/CreateTag.cs, ViewModels/DeleteTag.cs, ViewModels/PushTag.cs, Views/TagsView.axaml
Screens: sidebar, create-tag-sheet
Acceptance:
- [unit] Lightweight and annotated tags use the same args as C#.
- [self] Delete optionally removes the tag from remotes.
UX:
- Flow: sidebar Tags section lists Tags (click selects the tagged Commit in History); right-click Commit > "Create Tag…" -> sheet creates lightweight or annotated Tag -> sidebar and History update; right-click Tag > "Push…" or "Delete…"
- Surface: sidebar Tags section plus sheets for Create Tag, Push Tag, and Delete Tag
- States: toggling Annotated reveals optional message box; invalid or duplicate tag name shows inline error; Delete Tag offers "Also delete from all remotes" when remotes exist
- Words: section "Tags", titles "Create Tag", "Push Tag", "Delete Tag", "Annotated tag", "Also delete from all remotes", buttons "Create", "Push", "Delete" (destructive), "Cancel"
- Access: Return confirms Create/Push, Cancel default on Delete, Escape cancels; tags carry icon + tooltip with message
Status: done

### S-018 Merge a branch
As the user, I merge a branch into the current one from its context menu.
Ref: Commands/Merge.cs, ViewModels/Merge.cs, Views/Merge.axaml
Screens: merge-sheet
Acceptance:
- [unit] Default, `--no-ff`, `--squash` and `--no-commit` options build C# args.
- [self] On conflict, the repo shows the in-progress banner (S-026).
UX:
- Flow: right-click a non-current Branch in sidebar > "Merge into <current>…" -> Merge sheet shows Source, Into, and Mode -> Return merges -> History reloads; on conflict, switches to Local Changes with the in-progress merge banner
- Surface: sheet (short task that must finish or cancel)
- States: mode picker shows description for each option; conflict switches to Local Changes with "Merge in progress" banner and "Abort Merge" button; squash merge loads SQUASH_MSG into commit message
- Words: title "Merge Branch", "Source", "Into", "Mode", modes "Default", "Fast-forward", "No Fast-forward", "Squash", "Don't commit", buttons "Merge" and "Cancel"
- Access: Return confirms, Escape cancels; banner includes icon and text, never color alone
Status: done

### S-019 Search commits
As the user, I search history by message, author, SHA or file path.
Ref: ViewModels/SearchCommitContext.cs, Views/CommitSearchView.axaml, Commands/QueryCommits.cs (search modes)
Screens: history-search
Acceptance:
- [unit] Each search mode builds the same `log` args as C#.
- [self] Picking a result selects it in the history.
UX:
- Flow: View > Search Commits (⌘F) or search button in History header -> inline search bar opens with Mode picker and query field -> Return searches -> click a result to select that Commit in History -> Escape closes bar
- Surface: inline search bar and results strip at the top of History (repeated input beside the list)
- States: empty query shows no results panel; no matches shows "No matching commits"; matching rows show short SHA, subject, author, and date
- Words: modes "Message", "Author", "SHA", "File Path", "Content", toggle "Current branch only", placeholder "Search commits…", tooltip "Search commits (⌘F)"
- Access: ⌘F opens and focuses search input, Return searches, Escape closes; VoiceOver labels on search button, mode picker, and close button
Status: done

### S-020 Filter history by branch or tag
As the user, I include or exclude branches/tags from the history graph.
Ref: ViewModels/FilterModeInGraph.cs, Views/FilterModeSwitchButton.axaml, Models/HistoryFilter.cs
Depends: S-011
Screens: history
Acceptance:
- [unit] Filters map to the same `log` ref arguments as C#.
- [unit] Filters survive a restart per repo.
UX:
- Flow: right-click a Branch, folder, or Tag in sidebar -> "Include in History" or "Exclude from History" -> active filter strip appears above History and graph reloads -> click a chip's remove button or "Clear All" to reset -> filters persist per Repository across restarts
- Surface: inline status icon on sidebar rows plus compact filter strip above History (changes filter state on screen)
- States: no active filters hides the filter strip; included refs show eye icon; excluded refs show eye-slash icon; persisted per Repository in RepoUIStateStore
- Words: "Include in History", "Exclude from History", "Clear Filter", "Clear All", tooltips "Included in History", "Excluded from History"
- Access: distinct icons (eye / eye-slash) never color-only; VoiceOver labels describe ref name and filter mode
Status: done

### S-021 Manage remotes
As the user, I add, edit, prune and delete remotes.
Ref: Commands/Remote.cs, ViewModels/AddRemote.cs, ViewModels/EditRemote.cs, ViewModels/DeleteRemote.cs, ViewModels/PruneRemote.cs
Screens: add-remote-sheet
Acceptance:
- [unit] URL validation accepts https, ssh and scp-style URLs.
- [self] Adding a remote fetches it when asked.
UX:
- Flow: click "+" next to Remote in sidebar or Repository > Add Remote… -> fill Name, URL, and optional Fetch toggle -> click Add Remote -> remote added (and fetched if checked) and sidebar reloads; right-click any Remote for Fetch, Prune, Edit…, or Delete…
- Surface: sheets for Add Remote, Edit Remote, and Delete Remote (multi-field or destructive); immediate action for Fetch and Prune from context menu
- States: live validation for remote name format/duplicates and remote URL format/duplicates; primary button disabled while invalid or running; inline error on git failure
- Words: "Add Remote", "Edit Remote", "Delete Remote", "Prune", "Fetch immediately", "Without tags", "Remote URL"
- Access: labeled fields, Return submits, Escape cancels, VoiceOver label on sidebar "+" button
Status: done

### S-022 Set upstream
As the user, I set or unset the tracking branch of a local branch.
Ref: ViewModels/SetUpstream.cs, Views/SetUpstream.axaml
Depends: S-016
Screens: set-upstream-sheet
Acceptance:
- [self] Badge in sidebar updates after the change.
UX:
- Flow: right-click a local Branch in sidebar -> "Set Upstream…" -> pick a remote branch or toggle "Unset upstream" -> click Save -> runs `git branch <name> -u <remote/branch>` or `--unset-upstream` and reloads sidebar ahead/behind badges
- Surface: sheet (SetUpstreamSheet) — dedicated form picking tracking branch with unset toggle
- States: pre-selects current upstream or matching remote branch name; disables remote branch picker when "Unset upstream" is on; shows empty note if no remote branches exist; Save disabled when no change or running
- Words: "Set Upstream", "Local Branch", "Upstream", "Unset upstream", "Save", "Cancel"
- Access: labeled controls, Return saves, Escape cancels
Status: done

## M3 Stash and rewriting history

Goal: handle stashes, cherry-picks, resets, rebases and conflicts.

### S-023 Stash changes
As the user, I stash local changes with an optional message.
Ref: Commands/Stash.cs, ViewModels/StashChanges.cs, Views/StashChanges.axaml
Depends: S-002
Screens: stash-sheet
Acceptance:
- [unit] Options include untracked and "only staged", same args as C#.
UX:
- Flow: click Stash in toolbar, choose Repository > Stash Changes… (⌘⇧S), or right-click unstaged files > Stash Selected… -> pick after-stashing mode, optional message, and untracked/only-staged toggles -> click Stash -> working copy updates and reloads
- Surface: sheet (StashSheet) routed through RepoSheet.stash([LocalChange]?)
- States: toolbar/menu Stash disabled when no local changes exist; "Only staged" disabled or warns when no staged changes exist; "Include untracked" hidden when "Only staged" or specific files are selected; inline error on git failure
- Words: "Stash Changes", "After Stashing" ("Discard changes", "Keep staged", "Keep all"), "Message", "Only staged changes", "Include untracked files", "Stash", "Cancel"
- Access: labeled form controls, ⌘⇧S shortcut, Return stashes, Escape cancels
Status: done

### S-024 Browse, apply and drop stashes
As the user, I open the Stashes page, view a stash's changes, then apply, pop or drop it.
Ref: Commands/QueryStashes.cs, ViewModels/StashesPage.cs, ViewModels/ApplyStash.cs, ViewModels/DropStash.cs, ViewModels/ClearStashes.cs
Depends: S-023, S-003
Screens: stashes
Acceptance:
- [unit] Stash list parser reads name, message, date and parents.
- [snap] Stash list + changed files + diff.
- [self] "Clear all" asks for confirmation.
UX:
- Flow: click Stashes in sidebar (or ⌘3) -> browse/filter stashes on top, inspect changed files below, view diff on the right -> Apply… (sheet with Restore index / Drop after apply), Pop, Drop… (confirmation), or Clear All… (confirmation)
- Surface: Stashes workspace view in middle column + DiffView in detail column; sheets for Apply Stash, Drop Stash, and Clear All Stashes via RepoSheet
- States: empty state when no stashes exist; search filter narrows visible stashes; selecting a stash loads tracked + untracked files and auto-selects the first file
- Words: "Stashes", "Changed Files", "Filter stashes", "Clear All", "Apply…", "Pop", "Drop…", "Restore index", "Drop after applying"
- Access: ⌘3 navigates to Stashes, keyboard list navigation, accessible labels on action buttons
Status: done

### S-025 Cherry-pick and revert
As the user, I cherry-pick or revert a commit from its context menu.
Ref: Commands/CherryPick.cs, Commands/Revert.cs, ViewModels/CherryPick.cs, ViewModels/Revert.cs
Screens: cherry-pick-sheet
Acceptance:
- [unit] Multi-commit cherry-pick and mainline option for merge commits match C# args.
UX:
- Flow: right-click a Commit in History -> "Cherry-Pick…" or "Revert…" -> choose mainline (for merge commits), append-source (-x), and auto-commit options -> submit -> reloads History (or opens Local Changes if conflicts occur)
- Surface: sheets (CherryPickSheet, RevertSheet) routed through RepoSheet
- States: mainline parent picker shown only when target commit has multiple parents; inline error on non-conflict failure
- Words: "Cherry-Pick", "Revert Commit", "Commit", "Mainline", "Append source commit SHA", "Auto-commit changes", "Cancel"
- Access: labeled form controls, Return submits, Escape cancels
Status: done

### S-026 Resolve conflicts
As the user, during a merge, rebase, cherry-pick or revert I see conflicted files, pick ours/theirs or open a merge tool, then continue or abort.
Ref: ViewModels/InProgressContexts.cs, ViewModels/Conflict.cs, Commands/QueryConflictFileState.cs, Commands/MergeTool.cs, Views/Conflict.axaml
Depends: S-002
Screens: working-copy-conflict
Acceptance:
- [snap] Banner names the operation with Continue and Abort buttons.
- [self] "Use mine" / "Use theirs" resolves a file and stages it.
- [manual] External merge tool from settings opens on the file.
UX:
- Flow: during merge/rebase/cherry-pick/revert, Local Changes shows an operation banner (Continue, Skip when applicable, Abort); selecting a conflicted file shows ConflictDetailView with marker/reason, Mine/Theirs info, "Use Mine", "Use Theirs", and "Open Merge Tool" (configured in Settings > Tools)
- Surface: inline operation banner in Local Changes + inline ConflictDetailView in detail column + Tools tab in Settings
- States: Continue disabled while unresolved conflicts remain; Use Mine / Use Theirs resolves and stages immediately; error banner if merge tool is unconfigured or fails
- Words: "<Operation> in progress", "Continue", "Skip", "Abort", "Use Mine", "Use Theirs", "Open Merge Tool", "External Merge Tool"
- Access: conflict badge + marker + description (never color alone); VoiceOver labels on banner and resolution buttons
Status: done

### S-027 Reset current branch
As the user, I reset the current branch to a commit (soft, mixed, hard).
Ref: Commands/Reset.cs, ViewModels/Reset.cs, Views/Reset.axaml
Screens: reset-sheet
Acceptance:
- [snap] Hard mode shows a data-loss warning.
UX:
- Flow: right-click a Commit in History -> "Reset <branch> to Here…" -> pick Soft, Mixed (default), or Hard -> review mode description (and data-loss warning for Hard) -> click Reset -> reloads History and Local Changes
- Surface: sheet (ResetSheet) routed through RepoSheet.reset(Commit, ResetMode)
- States: Soft keeps staged and working files; Mixed unstages but keeps working files; Hard shows prominent warning banner and destructive primary button; inline error on failure
- Words: "Reset Current Branch", "Branch", "Move To", "Mode" ("Soft", "Mixed", "Hard"), "Hard reset permanently discards all uncommitted changes and cannot be undone.", "Reset", "Cancel"
- Access: labeled controls, warning icon paired with text, Return resets, Escape cancels
Status: done

### S-028 Rebase
As the user, I rebase the current branch onto another branch or commit.
Ref: Commands/Rebase.cs, ViewModels/Rebase.cs
Depends: S-026
Screens: rebase-sheet
Acceptance:
- [unit] `--autostash` option matches C#.
UX:
- Flow: right-click a Branch in sidebar ("Rebase <current> onto <branch>…") or Commit in History ("Rebase <current> onto Here…") -> configure Auto-stash (--autostash) and Bypass hooks (--no-verify) -> click Rebase -> reloads History or switches to Local Changes if conflicts occur
- Surface: sheet (RebaseSheet) routed through RepoSheet.rebase(RebaseTarget)
- States: Auto-stash defaults on; spinner while running; routes to Local Changes banner on conflict; inline error on failure
- Words: "Rebase", "Branch", "Onto", "Auto-stash local changes", "Bypass hooks", "Cancel"
- Access: labeled controls, Return starts rebase, Escape cancels, tooltips showing git flags
Status: done

### S-029 Interactive rebase
As the user, I reorder, squash, fixup, reword or drop commits from a list, then start the rebase.
Ref: Commands/InteractiveRebase.cs, Commands/QueryCommitsForInteractiveRebase.cs, ViewModels/InteractiveRebase.cs, Views/InteractiveRebase.axaml
Depends: S-028
Screens: interactive-rebase
Acceptance:
- [unit] Generated todo file matches C# output for each action.
- [self] Drag reorders rows; keyboard shortcuts set the action.
UX:
- Flow: right-click a Commit in History -> "Interactive Rebase from Here…" -> drag rows (or use Up/Down buttons) to reorder, choose Pick/Reword/Edit/Squash/Fixup/Drop via row menu or keys P/R/E/S/F/D, edit reword message inline -> click Start Rebase -> reloads History or switches to Local Changes on Edit/conflict
- Surface: wide sheet (InteractiveRebaseSheet, 640 pt) routed through RepoSheet.interactiveRebase(Commit)
- States: oldest non-dropped commit cannot squash/fixup (auto-normalized to Pick); dropped rows dimmed with strikethrough; reword message editor shown for selected reword/edit row; empty state when no commits sit above base
- Words: "Interactive Rebase", "Pick", "Reword", "Edit", "Squash", "Fixup", "Drop", "Start Rebase", "Cancel"
- Access: drag reorder plus Move Up/Down buttons, keyboard shortcuts (P/R/E/S/F/D) with visible legend, action badges with label + color
Status: done

### S-030 Stage individual hunks and lines
As the user, I stage, unstage or discard a selected hunk or lines from the diff.
Ref: ViewModels/TextDiffContext.cs, Models/DiffResult.cs (patch generation), Commands/Apply.cs
Depends: S-003, S-004
Screens: diff-unified
Acceptance:
- [unit] Generated partial patch applies with `git apply --cached` for added, deleted and mixed selections.
UX:
- Flow: view an unstaged or staged local file in unified Diff -> click "Stage Hunk" / "Discard Hunk" / "Unstage Hunk" on a hunk header, or click changed (+/-) lines (Shift-click for range) and click "Stage N Lines" / "Discard N Lines" / "Unstage N Lines" in the diff header -> working copy and diff reload immediately
- Surface: inline buttons on hunk indicator rows + inline selection action controls in the diff header (direct manipulation, no modal)
- States: hunk/line actions shown only for local tracked unstaged/staged files (hidden for commits, stashes, untracked, conflicted); selection clears on file change or after apply; inline error banner if git apply fails
- Words: "Stage Hunk", "Unstage Hunk", "Discard Hunk", "Stage N Lines", "Unstage N Lines", "Discard N Lines", "Clear"
- Access: distinct text labels and tooltips on hunk/line buttons; selected diff lines show both a leading accent bar and background highlight
Status: done

## M4 Speed and inspection

### S-031 Repository tabs
As the user, I open several repos as tabs in one window and switch with Command-1…9.
Ref: ViewModels/Launcher.cs, ViewModels/LauncherPage.cs, Views/LauncherTabBar.axaml
Screens: tabs
Acceptance:
- [unit] Open tabs restore after restart.
- [self] Closing the last tab returns to the welcome page.
Note: ⌘1–3 stay on Local Changes / History / Stashes as in the C# hotkey list; tabs switch with ⌘⌥← / ⌘⌥→, ⌘T new, ⌘W close.
Status: done

### S-032 Command palettes
As the user, I press Command-K and jump to a repo, branch to checkout, file, or action by typing.
Ref: ViewModels/RepositoryCommandPalette.cs, ViewModels/CheckoutCommandPalette.cs, ViewModels/OpenFileCommandPalette.cs, ViewModels/LauncherPagesCommandPalette.cs
Screens: command-palette
Acceptance:
- [unit] Fuzzy match ranks the same as C# for a fixture list.
Note: one ⌘K palette with Tabs, Repositories, Actions, Checkout and Open File sections (C# uses separate ⌘P / ⌘⇧P palettes; ⌘⇧P is Push here until S-038).
Status: done

### S-033 Blame
As the user, I open blame for a file and see author and commit per line.
Ref: Commands/Blame.cs, ViewModels/Blame.cs, Views/Blame.axaml
Screens: blame
Acceptance:
- [unit] Blame porcelain parser.
- [self] Clicking a commit selects it in history.
Note: opens as a sheet from the file context menu in commit Changes and Local Changes.
Status: done

### S-034 File and folder history
As the user, I see every commit that touched a file or folder, with the diff at each.
Ref: Commands/QueryFileHistory.cs, ViewModels/FileHistories.cs, ViewModels/DirHistories.cs
Screens: file-history
Acceptance:
- [unit] Follows renames (`--follow`) like C#.
Note: sheet from the file context menu (commit Changes: File / Folder History; Local Changes: File History).
Status: done

### S-035 Compare two revisions
As the user, I select two commits (or a commit and the working tree) and see the changes between them.
Ref: Commands/CompareRevisions.cs, ViewModels/RevisionCompare.cs, ViewModels/Compare.cs
Depends: S-003
Screens: compare
Acceptance:
- [self] Swap button reverses the direction.
Note: History context menu: Compare with Selected / HEAD / Working Tree. Swap direction checked in `CompareRevisionsTests`.
Status: done

### S-036 Browse files at a revision
As the user, I browse the file tree of a commit and view a file's content as it was.
Ref: Commands/QueryRevisionObjects.cs, Commands/QueryFileContent.cs, ViewModels/RevisionFileTreeNode.cs, Views/RevisionFiles.axaml
Screens: revision-files
Acceptance:
- [snap] Text with syntax highlighting; images shown; binary shows size.
- [self] "Save As…" writes the file (Commands/SaveRevisionFile.cs).
Note: "Files" tab in commit details. Save As byte-exactness checked in `RevisionFilesTests`; highlighter is a small regex one (keywords, strings, comments, numbers).
Status: done

### S-037 Image diff
As the user, I compare old and new versions of an image side by side, by swipe, or by blend.
Ref: Views/ImageDiffView.axaml, ViewModels/ImageSource.cs
Depends: S-003
Screens: image-diff
Acceptance:
- [snap] Three modes with size and dimensions shown.
Note: snapshots `image-diff`, `image-diff-swipe`, `image-diff-blend` use a generated `/tmp/SourceGit-seed-images` repo.
Status: done

### S-038 Menu commands and shortcuts
As the user, every frequent action has a menu item and shortcut matching the C# hotkey list.
Ref: Views/Hotkeys.axaml
Screens: hotkeys
Acceptance:
- [self] Each shortcut in the C# Hotkeys page triggers its action.
Note: snapshot self-check verifies every macOS key from the C# page is a menu key equivalent. Not yet: ⌃` terminal (S-043), ⌘⌥P workspaces, ⌘-/= zoom, ⌘J detail panel. View shortcuts now follow C#: ⌘1 History, ⌘2 Local Changes; Open Repository moved to ⌘L, Search Commits to ⌘⇧F, Fetch/Pull/Push to ⌘↓ / ⌘⇧↓ / ⌘⇧↑, New Branch to ⌘B.
Status: done

## M5 Repos and system

### S-039 Clone a repository
As the user, I clone from a URL into a folder and the repo opens when done.
Ref: Commands/Clone.cs, ViewModels/Clone.cs, Views/Clone.axaml
Depends: S-010
Screens: clone-sheet
Acceptance:
- [snap] Progress shows git output.
- [unit] Folder name defaults from the URL.
Note: ⌘R, welcome page and File menu. Parent folder is remembered (`defaultCloneDir`, editable in S-042). Submodule init after clone waits for S-045.
Status: done

### S-040 Init a repository
As the user, I open a folder that is not a repo and choose to init it.
Ref: Commands/Init.cs, ViewModels/Init.cs
Screens: init-sheet
Acceptance:
- [self] After init, repo opens with an empty history.
Note: Open Repository runs `rev-parse --show-toplevel` first; a subfolder opens its repo root, a plain folder shows the init sheet.
Status: done

### S-041 Organize welcome page into groups
As the user, I group repos into folders, rename, move and delete entries, and scan a folder for repos.
Ref: ViewModels/RepositoryNode.cs, ViewModels/CreateGroup.cs, ViewModels/MoveRepositoryNode.cs, ViewModels/ScanRepositories.cs
Depends: S-001
Screens: welcome
Acceptance:
- [unit] Tree saves and restores.
- [self] Drag a repo into a group.
Note: Groups are paths (`Work/Clients`) on each entry plus a `recent.groups.json` for empty groups; old files still load. Drop on the list background moves to top level. Delete Group removes its entries from the list only. Scan adds found repos to a group named after the folder.
Status: done

### S-042 Preferences
As the user, I set git user name/email, default clone dir, diff/merge tool, terminal, editor, theme and font.
Ref: ViewModels/Preferences.cs, Views/Preferences.axaml
Screens: settings
Acceptance:
- [unit] Settings persist across restarts.
- [self] Git identity writes `git config --global`.
Note: Settings live in `preferences.json` (`GitCore/Preferences.swift`), migrated once from the old UserDefaults keys. Snapshot mode keeps them and `GIT_CONFIG_GLOBAL` in /tmp. One merge-tool command, as in C#; a separate diff tool waits for an "open in diff tool" action.
Status: done

### S-043 Open in Finder, terminal and editor
As the user, I open the repo in Finder, my terminal, or my editor from the toolbar.
Ref: Native/MacOS.cs, Models/ExternalTool.cs, Models/ShellOrTerminal.cs
Depends: S-042
Screens: toolbar
Acceptance:
- [manual] Terminal and VS Code open at the repo path.
Note: Toolbar "Open In" menu and Repository menu (⌃` terminal). Runs `open -a <app> <path>` like C#; apps come from Settings > Tools. Manual check not run by the loop.
Status: done

### S-044 Repository settings
As the user, I edit per-repo user identity, GPG signing, issue tracker rules and commit templates.
Ref: ViewModels/RepositoryConfigure.cs, Views/RepositoryConfigure.axaml
Screens: settings-repositories-repository
Acceptance:
- [unit] Values write to the repo's local config.
Note: Repository menu > Repository Settings…. General also has HTTP proxy and prune-on-fetch like C#. Commit templates are saved per repo in `repo-ui-states.json` and show as a Templates menu over the commit message; no `${files:N}` slices or regex rewrites yet.
Status: done

### S-045 Submodules
As the user, I see submodules, add, update, open, and remove them.
Ref: Commands/Submodule.cs, Commands/QuerySubmodules.cs, ViewModels/SubmoduleCollection.cs, ViewModels/AddSubmodule.cs, ViewModels/UpdateSubmodules.cs, ViewModels/DeleteSubmodule.cs
Screens: submodules
Acceptance:
- [unit] Submodule status parser (modified, uninitialized, out of sync).
- [self] Opening a submodule opens it as a repo.
Note: Sidebar "Submodules" section with status dots, double-click opens a tab, context menu Update / Update from Remote / Remove; header buttons Update All and Add. No set-url / set-branch editing yet.
Status: done

### S-046 Worktrees
As the user, I list, add, open and remove worktrees.
Ref: Commands/Worktree.cs, ViewModels/AddWorktree.cs, ViewModels/RemoveWorktree.cs, ViewModels/PruneWorktrees.cs
Screens: worktrees
Acceptance:
- [unit] `worktree list --porcelain` parser.
Note: Sidebar "Worktrees" section (the current one hidden), double-click opens a tab, Lock/Unlock, Remove with force, Prune. Add creates a new branch or checks out a free local branch; folder defaults to `<repo>-<branch>` next to the repo. Remote-branch tracking option not ported.
Status: done

### S-047 Command log
As the user, I see every git command the app ran with its output.
Ref: ViewModels/CommandLog.cs, ViewModels/ViewLogs.cs, Views/ViewLogs.axaml
Screens: logs
Acceptance:
- [self] Each Git.run call appears with args, duration and exit code.
Note: `GitCore/CommandLog.swift` records every `runCapture`/`runStreaming` process (last 1000, in memory, output capped at 8 KB). Repository menu > Command Log shows this repo's commands newest first, failed-only filter, output pane. Also fixed: the worktree list hid the current repo by URL equality, which missed `/tmp` vs `/private/tmp`.
Status: done

### S-047a Repository cleanup (GC)
As the user, I run `git gc --prune=now` on the active repository from the Repository menu and see progress, completion, or error feedback.
Ref: Commands/GC.cs, ViewModels/Cleanup.cs, Views/Cleanup.axaml
Acceptance:
- [unit] `GCCommand` runs `git gc --prune=now` and packs objects cleanly.
UX:
- Flow: Repository > Cleanup (GC)… or ⌘K "Cleanup (GC)…" -> Cleanup sheet -> Return / "Clean Up" runs with live progress -> inline completion checkmark with "Done"; Escape cancels
- Surface: sheet (`CleanupSheet`, 480 pt) routed through `RepoSheet.cleanup`
- States: ready, running (progress spinner + last git output line), completed (checkmark + "Done"), error (inline selectable git error)
- Words: title "Cleanup Repository", command preview `git gc --prune=now`, buttons "Clean Up", "Done", "Cancel"
- Access: Return confirms, Escape cancels, watcher suspended during GC
Status: done

### S-047b Trust repository (`safe.directory`)
As the user, when opening a repository fails with Git's dubious ownership error, I can review the warning and trust the repository so it opens.
Ref: Commands/AddSafeDirectory.cs, Models/SafeDirectories.cs, ViewModels/TrustRepository.cs, Views/TrustRepository.axaml
Screens: trust-repo-sheet
Acceptance:
- [unit] `SafeDirectoryCommand` detects dubious ownership / unsafe repository errors, parses git's suggested `safe.directory` value, and writes to `GIT_CONFIG_GLOBAL` via `git config --global --add safe.directory <path>`.
- [snap] `trust-repo-sheet` renders cleanly in light and dark mode and passes `check-layout.swift`.
UX:
- Flow: Open Repository… on an untrusted folder -> `TrustRepositorySheet` explains the warning and shows the exact `git config` command -> "Trust Repository" adds the path to global `safe.directory` and retries opening -> Escape cancels
- Surface: sheet (`TrustRepositorySheet`, 480 pt) routed through `LauncherSheet.trustRepo`
- States: warning banner with git's first error line, monospaced command preview, inline error if trusting or reopening fails
- Words: title "Untrusted Repository", buttons "Trust Repository" and "Cancel"
- Access: warning icon paired with text (never color alone), Return confirms, Escape cancels, long paths truncated in the middle with full path in tooltip
Status: done

## M6 Polish and power features

### S-048 Context menus everywhere
As the user, right-click on commits, branches, tags, files and stashes gives the same actions as the C# app.
Ref: ViewModels/Histories.cs, ViewModels/Repository.cs (CreateContextMenu… methods)
Screens: commit-context-menu
Acceptance:
- [self] Every menu item from C# exists or is listed in Dropped.
UX:
- Flow: right-click a Commit, Branch, Remote, Tag, Local Change, Commit Change, or Stash -> native macOS context menu opens with actions grouped by domain (navigate/mutate, compare, open/reveal, copy, destructive)
- Surface: native SwiftUI `.contextMenu` attached directly to each list/sidebar row (changes or acts on the clicked item)
- States: unavailable actions (e.g., Open/Show in Finder for deleted files, Open in Browser for non-HTTP remotes, Copy Message for lightweight tags) are omitted rather than broken; git errors surface in `localChangesError` or `error`
- Words: "Checkout (Detached HEAD)", "Checkout This Revision", "Compare with HEAD", "Compare with Upstream", "Create Pull Request…", "Open in Browser", "Open File", "Show in Finder", "Copy", "Copy SHA", "Copy Short SHA", "Copy Subject", "Copy Commit Message", "Copy Author", "Copy Branch Name", "Copy URL", "Copy Relative Path", "Copy Full Path", "Copy Message"
- Access: standard macOS context menu keyboard navigation (Control-click / VoiceOver actions)
Status: done

### S-049 Drag and drop
As the user, I drop a folder on the window to open it, and drag files between unstaged and staged.
Ref: Views/Launcher.axaml.cs, Views/WorkingCopy.axaml.cs
Screens: working-copy
Acceptance:
- [manual] Both drags work.
UX:
- Flow: drag a folder from Finder onto the SourceGit window -> opens the Repository (or prompts Init/Trust) in a tab; drag one or more rows between Unstaged and Staged in Local Changes -> stages or unstages them immediately
- Surface: inline drop targets on the main window and on the Unstaged / Staged lists (direct manipulation)
- States: valid drop target highlights with an accent stroke border; dropping a non-folder onto the window is ignored; dropping onto the same list is a no-op
- Words: no extra chrome; standard macOS drag preview of the dragged row(s)
- Access: Space key, double-click, and Stage/Unstage buttons remain full keyboard alternatives
Status: done

### S-050 Add to .gitignore and assume-unchanged
As the user, I ignore a file or pattern, or mark a file assume-unchanged.
Ref: ViewModels/AddToIgnore.cs, Commands/AssumeUnchanged.cs, ViewModels/AssumeUnchangedManager.cs
Screens: add-to-ignore-sheet
Acceptance:
- [unit] Pattern written to the right .gitignore.
UX:
- Flow: right-click an untracked file in Local Changes > Add to .gitignore > pick file/extension/folder -> Add to .gitignore sheet -> pick target (`.gitignore`, subfolder `.gitignore`, or `.git/info/exclude`) -> Return adds pattern and refreshes; right-click a tracked file > Assume Unchanged hides local edits, and Repository > Assume-Unchanged Files… lists and unmarks them
- Surface: sheet (`AddToIgnoreSheet` and `AssumeUnchangedSheet`, 480 pt) routed through `RepoSheet`
- States: switching target updates relative pattern; `.git/info/exclude` shows local-only caption; empty Assume-Unchanged list shows empty state
- Words: "Add to .gitignore", "Ignore File", "Pattern", "Add", "Assume Unchanged", "Assume-Unchanged Files…", "Track Again"
- Access: Return confirms, Escape cancels; long paths truncated in the middle with full path tooltip
Status: done

### S-051 Patches and archives
As the user, I save changes as a patch, apply a patch, and export an archive of a revision.
Ref: Commands/SaveChangesAsPatch.cs, Commands/FormatPatch.cs, Commands/Apply.cs, Commands/Archive.cs
Screens: apply-sheet
Acceptance:
- [unit] Same args as C#.
UX:
- Flow: Repository > Apply Patch… -> Apply Patch sheet -> choose `.patch` file and whitespace option -> Return applies to working tree and opens Local Changes; right-click Commit or Local Changes > Save as Patch… -> save panel writes `.patch`; right-click Commit/Branch/Tag > Export Archive… -> Export Archive sheet writes `.zip`
- Surface: sheets (`ApplyPatchSheet` and `ArchiveSheet`, 480 pt) routed through `RepoSheet`, plus native `NSSavePanel` for Save as Patch…
- States: Apply disabled until patch path is set; Whitespace picker disabled when Ignore whitespace is enabled; git errors shown inline
- Words: "Apply Patch", "Patch File", "Ignore whitespace changes", "Whitespace", "Apply", "Save as Patch…", "Export Archive…", "Export Archive"
- Access: Return confirms, Escape cancels; standard macOS file panels
Status: done

### S-052 Git LFS
As the user, I track patterns, fetch, pull, push, prune and lock LFS files.
Ref: Commands/LFS.cs, ViewModels/LFS*.cs
Screens: lfs-locks
Acceptance:
- [self] Track, locks, fetch, pull, push and prune only show when the repo uses LFS; Install Hooks always does.
UX:
- Flow: when the Repository uses Git LFS, Repository > Git LFS submenu offers Track Pattern…, Locks…, Fetch, Pull, Push, and Prune, and always Install Hooks; Local Changes file context menu also offers Git LFS > Track / Lock / Unlock
- Surface: Repository submenu + sheets (`LFSTrackSheet` 480 pt, `LFSLocksSheet` 640 pt) routed through `RepoSheet`
- States: LFS menu has only Install Hooks when repo does not use LFS; Locks sheet shows loading spinner, empty "No LFS Locks", or list with Unlock / Force Unlock; git errors shown inline
- Words: "Git LFS", "Install Hooks", "Track Pattern…", "Locks…", "Git LFS Locks", "Unlock", "Force Unlock", "Track with Git LFS"
- Access: lock icon paired with text (never color alone); Escape closes; Reload button has tooltip and VoiceOver label
Status: done

### S-053 Git flow
As the user, I init git-flow and start/finish feature, release and hotfix branches.
Ref: Commands/GitFlow.cs, ViewModels/InitGitFlow.cs, ViewModels/GitFlowStart.cs, ViewModels/GitFlowFinish.cs
Screens: gitflow-sheet
Acceptance:
- [unit] Same args as C#.
UX:
- Flow: Repository > Git Flow > Initialize Git Flow… configures branch names and prefixes; once initialized, Repository > Git Flow offers Start Feature/Release/Hotfix…, and right-clicking a git-flow branch offers Finish Feature/Release/Hotfix…
- Surface: sheets (`GitFlowInitSheet`, `GitFlowStartSheet`, `GitFlowFinishSheet`, 480 pt) routed through `RepoSheet`
- States: Initialize disabled until required branch/prefix fields are non-empty; Finish shows Rebase option for features plus Squash and Keep Branch toggles; git errors shown inline
- Words: "Git Flow", "Initialize Git Flow…", "Start Feature…", "Start Release…", "Start Hotfix…", "Finish Feature", "Finish Release", "Finish Hotfix"
- Access: Return confirms, Escape cancels; grouped Form labels
Status: done

### S-054 Custom actions
As the user, I define shell commands with placeholders and run them on the repo, a branch or a commit.
Ref: Models/CustomAction.cs, ViewModels/ExecuteCustomAction.cs, ViewModels/ConfigureCustomActionControls.cs
Screens: custom-action-sheet
Acceptance:
- [unit] Placeholder expansion (`${REPO}`, `${SHA}`, `${BRANCH}`…) matches C#.
UX:
- Flow: Repository > Custom Actions… opens Custom Actions sheet to add, run, or delete per-repository shell commands; scoped actions also appear in a Custom Actions submenu on matching commits, branches, tags, remotes, and files -> Execute sheet previews the expanded command and shows stdout/stderr and exit code
- Surface: sheets (`CustomActionsSheet` 640 pt, `ExecuteCustomActionSheet` 480 pt) routed through `RepoSheet`
- States: empty state explains placeholders; Run button disabled while executing; exit code badge distinguishes success vs non-zero exit with text + color
- Words: "Custom Actions", "Custom Actions…", "New Action…", "Add Action", "Run", "Wait for command to finish"
- Access: Escape closes, Return runs; command preview and output are selectable
Status: done

### S-055 Statistics
As the user, I see commit counts per author by week, month and year.
Ref: Commands/Statistics.cs, ViewModels/Statistics.cs
Screens: statistics
Acceptance:
- [snap] Chart and author table.
UX:
- Flow: Repository > Statistics… -> Statistics sheet -> switch Week / Month / Year / All segmented control -> click an author row to highlight their commits on the bar chart -> Escape closes
- Surface: wide sheet (`StatisticsSheet`, 640 pt) routed through `RepoSheet.statistics`
- States: loading spinner while querying `git log`, empty period state, chart + author list with selected author filter chip
- Words: "Repository Statistics", "Week", "Month", "Year", "All", "commits", "authors", "Done"
- Access: Escape closes; author counts and labels readable in light and dark mode
Status: done

### S-056 Bisect
As the user, I start a bisect, mark commits good or bad, and see the result.
Ref: Commands/Bisect.cs, ViewModels/InProgressContexts.cs
Screens: bisect-banner
Acceptance:
- [self] Banner shows good/bad/skip/reset.
UX:
- Flow: Repository > Bisect > Start Bisect (or Commit context menu > Start Bisect) -> inline Bisect banner appears at top of History showing current status/result with Good, Bad, Skip, and Reset buttons -> Reset exits bisect and restores the original branch
- Surface: inline banner at top of History (`HistoryView.bisectBanner`) plus Repository > Bisect submenu and Commit context menu actions
- States: inactive hides banner; active shows status line (remaining steps or `"<sha> is the first bad commit"`) with Good / Bad / Skip / Reset controls
- Words: "Bisect", "Start Bisect", "Bisect in progress", "Good", "Bad", "Skip", "Reset"
- Access: icon + text labels on banner and buttons (never color alone); tooltips explain each action
Status: done

### S-057 Conventional commit builder
As the user, I build a commit message from type, scope and description fields.
Ref: ViewModels/ConventionalCommitMessageBuilder.cs
Depends: S-005
Screens: conventional-commit-sheet
Acceptance:
- [unit] Output format matches C#.
UX:
- Flow: click Conventional Commit button in Local Changes commit header -> Conventional Commit sheet -> pick Type, optional Scope, Description, optional Detail, Breaking Changes, Closed Issue -> live preview updates -> Apply fills the Commit message box
- Surface: sheet (`ConventionalCommitSheet`, 480 pt) routed through `RepoSheet.conventionalCommit`
- States: Apply disabled until Description is non-empty; Breaking Changes adds `!` to header and `BREAKING CHANGE:` footer
- Words: "Conventional Commit", "Type", "Scope", "Description", "Detail", "Breaking Changes", "Closed Issue", "Preview", "Apply"
- Access: Return applies, Escape cancels; button in Local Changes header has tooltip and VoiceOver label
Status: done

### S-058 Comprehensive search and filtering
As the user, I can reliably open the Command Palette with `⌘K`, trigger context-aware search with `⌘F` or the toolbar Search button, filter files in Local Changes, Commit Detail, and Compare, find text inside diffs, navigate Commit Search results with the keyboard and toggles, and filter Submodules and Worktrees in the sidebar.
Ref: Views/WorkingCopy.axaml, Views/CommitChanges.axaml, Views/RevisionCompare.axaml, Views/CommitSearchView.axaml, Views/Repository.axaml
Depends: S-002, S-003, S-014, S-032
Screens: history, changes, stashes
Acceptance:
- [e2e] `⌘K` opens Command Palette reliably from the unified View menu without duplicate View menus or stale key-window disabling.
- [e2e] Toolbar Search button and `⌘F` route to the active view's search/filter (History -> Commit Search, Local Changes -> file filter, Stashes -> stash filter).
- [unit] Local Changes filter, Commit/Compare changed-files filter, Find in Diff matcher, Commit Search regex/case-sensitive flags & history, and Sidebar Submodules/Worktrees filter all pass unit tests.
- [snap] Light and dark snapshots show toolbar Search button, Local Changes filter bar, Commit Detail changes filter, and Diff Find bar cleanly on grid.
UX:
- Flow: `⌘K` opens Command Palette (Escape closes); toolbar Search button or `⌘F` focuses the active view's search/filter (Escape clears/closes); `⌘⇧F` opens Commit Search from any page; `⌘⌥F` focuses Sidebar filter; `⌘F` in Diff opens Find in Diff with `⌘G`/`⌘⇧G` next/previous match
- Surface: toolbar button + inline filter/find bars inside History, Local Changes, Commit Detail, Compare, Diff, and Sidebar (changes one value / filters on screen)
- States: empty filter shows all items; no matches shows inline "No matching files" / "No matching commits" / "0 of 0" with Clear action; Commit Search shows match count, recent queries menu, and regex/case-sensitive toggles
- Words: "Search", "Command Palette…", "Find…", "Find Next", "Find Previous", "Filter files…", "Filter changed files…", "Find in diff…", "Filter sidebar…", "Case Sensitive", "Regular Expression", "Recent Searches"
- Access: full keyboard flow (`⌘K`, `⌘F`, `⌘⇧F`, `⌘⌥F`, `⌘G`, `⌘⇧G`, `↑`/`↓`, `Return`, `Esc`); every icon-only button has `.help(...)` and `.accessibilityLabel(...)`
Status: done

## M7 Safer commits, remotes and checkouts

### S-065 Amend shows the whole commit
As the user, with Amend on I see in Staged everything the final commit will contain, not only what I staged since.
Ref: Commands/QueryStagedChangesWithAmend.cs, Commands/UpdateIndexInfo.cs, ViewModels/WorkingCopy.cs (`_useAmend`)
Swift: `Sources/GitCore/AmendedChanges.swift`, `Sources/GitCore/Staging.swift`, `Sources/GitCore/TextDiff.swift`, `Sources/CairnMac/RepoModel+LocalChanges.swift`
Depends: S-005
Screens: working-copy-amend
Acceptance:
- [unit] With Amend on, Staged lists the index compared with the first parent of HEAD; renames, deletions and paths with brackets or spaces included.
- [unit] The first commit (no parent) lists every file as added; a merge commit is compared with its first parent.
- [unit] The diff, image diff and Save as Patch of a staged file use the same parent.
- [unit] Unstaging a file or a hunk that is already in HEAD takes it out of the commit and leaves the file on disk alone.
- [unit] Amending after that writes exactly what Staged showed.
- [self] Turning Amend off shows only the new changes again. Amend turns off when HEAD moves; a message the user edited stays.
- [snap] `working-copy-amend` in light and dark.
UX:
- Flow: Amend checkbox -> Staged fills with the whole commit, message loads -> unstage what should not be in it -> Commit. Clearing the checkbox is the way back
- Surface: inline, the existing Staged list and diff (changes what is already on screen)
- States: "No commits to amend." when there is no commit; nothing left in Staged commits an empty commit, as before
- Words: tooltip "Replace the last commit. Staged shows everything it will contain."
- Access: no new control; the checkbox keeps its place in the focus order
Status: done

### S-066 Turn commit signing off for one repository
As the user, I stop signing commits in one repository while my global git setting signs them everywhere else.
Ref: ViewModels/RepositoryConfigure.cs (`GPGCommitSigningEnabled`)
Swift: `Sources/GitCore/RepositoryConfig.swift`, `Sources/CairnMac/RepositorySettingsView.swift`
Depends: S-044
Screens: settings-repositories-repository
Acceptance:
- [unit] Off writes `commit.gpgsign=false` locally, On writes `true`, Use Global Setting removes the key.
- [unit] Every spelling git accepts is read (`yes`, `on`, `1`, a key with no value), and saving without a change writes nothing.
- [unit] With a global `true` and a local Off, a commit succeeds without a signing key.
- [unit] "Sign tags with GPG" and "Prune remote branches on fetch" have the same three choices.
- [snap] `settings-repositories-repository` in light and dark.
UX:
- Flow: Repository Settings > General > Signing -> pick On, Off or Use Global Setting -> Save. Escape cancels
- Surface: inline pop-up menu in the existing form, in place of the checkbox (one value, three states)
- States: the first choice names what it resolves to: "Use Global Setting (On)"
- Words: "Sign commits with GPG", "Use Global Setting (On)", "Use Global Setting (Off)", "On", "Off"
- Access: standard pop-up menu, read by VoiceOver with its label
Status: done

### S-067 An SSH key per remote
As the user, I choose the SSH key a remote uses, so two accounts on one host work side by side.
Ref: ViewModels/AddRemote.cs, ViewModels/EditRemote.cs (`SSHKey`, `ValidateSSHKey`)
Swift: `Sources/GitCore/RemoteCommand.swift`, `Sources/CairnMac/RemoteSheets.swift`
Depends: S-021
Screens: add-remote-sheet, edit-remote-sheet
Acceptance:
- [unit] The key is stored in `remote.<name>.sshkey`, the key SourceGit uses; `~` is written as a full path; an empty field removes it.
- [unit] The key follows a renamed remote, and goes away when the URL is no longer SSH.
- [unit] Add Remote stores the key before its first fetch.
- [self] The field shows only for SSH URLs; a path with no file blocks the sheet with a message.
- [snap] `edit-remote-sheet` with an SSH URL, light and dark.
UX:
- Flow: Add Remote / Edit Remote -> type an SSH URL -> SSH Key appears -> type a path or Choose… -> Add Remote / Save. Escape cancels
- Surface: inline row in the two existing sheets (one value)
- States: empty shows "Use default key"; missing file "No SSH key at this path." under the form; hidden for other URLs
- Words: "SSH Key", "Use default key", "Choose…", tooltip "Choose a private key file"
- Access: Tab moves URL -> SSH Key -> Choose…; the file panel opens in ~/.ssh with hidden files shown
Status: done

### S-068 Safer force push
As the user, my force push is refused when the remote has commits I fetched but never looked at.
Ref: Commands/Push.cs
Swift: `Sources/GitCore/PushCommand.swift`, `Sources/CairnMac/PushSheet.swift`
Depends: S-009
Screens: push-sheet
Acceptance:
- [unit] A force push after a background fetch of someone else's commit is refused; the remote keeps that commit.
- [unit] Amend and force push works in a fresh clone (no reflog for `origin/main` yet), with `core.logAllRefUpdates=false`, and to a remote branch with another name.
- [unit] After a pull that brings the commit in, the same force push works.
UX:
- Flow: Push -> Force push (with lease) -> Push -> refused: banner with Pull… -> Pull sheet
- Surface: the existing banner in the Push sheet
- States: a refused force push says why and no longer suggests a force push
- Words: "The remote branch has commits yours never included. Pull them first, so the force push doesn’t delete them."
- Access: unchanged
Status: done

### S-069 No merge tool for conflicts with one side
As the user, I am not offered a merge tool for a conflict where one side deleted the file.
Ref: ViewModels/Conflict.cs (`BothAdded or BothModified`)
Swift: `Sources/GitCore/LocalChanges.swift`, `Sources/CairnMac/ConflictDetailView.swift`, `Sources/CairnMac/LocalChangesView.swift`
Depends: S-026
Screens: working-copy-conflict, working-copy-conflict-deleted
Acceptance:
- [unit] Only "both added" and "both modified" conflicts can use a merge tool.
- [self] Open Merge Tool is missing from the conflict card and the context menu of the others; Use Mine and Use Theirs stay.
UX:
- Flow: select a deleted-file conflict -> Use Theirs or Use Mine
- Surface: existing conflict card and context menu; the button is hidden, since it can never work there
- Words: unchanged
- Access: unchanged
Status: done

### S-070 Overwrite a local branch when checking out a remote one
As the user, I check out a remote branch over an existing local branch, and I am warned before commits are lost.
Ref: ViewModels/CreateBranch.cs (`AllowOverwrite`)
Swift: `Sources/GitCore/CheckoutCommand.swift`, `Sources/CairnMac/CheckoutSheet.swift`, `Sources/CairnMac/RepoModel+Checkout.swift`
Depends: S-013
Screens: checkout-sheet
Acceptance:
- [unit] The count of commits that would be lost leaves out those another branch, a tag or a remote holds.
- [unit] Overwriting moves the branch to the remote one and sets its upstream, also when it is the current branch.
- [self] With a name that is taken, Checkout is disabled until "Overwrite existing branch" is on; a new name turns it off again.
- [self] When commits would be lost, a dialog says how many, and Cancel changes nothing.
- [self] Create Branch shows the same dialog when "Overwrite existing branch" would lose commits.
- [snap] `checkout-overwrite-sheet` in light and dark.
UX:
- Flow: double-click origin/x while x has its own commits -> Checkout sheet -> new name, or Overwrite existing branch -> Checkout -> dialog when commits would be lost -> done. Cancel at each step
- Surface: checkbox in the existing sheet, shown only when the name is taken; alert for losing commits (rare action that destroys data)
- States: "A local branch named "x" already exists." until the checkbox is on
- Words: "Overwrite existing branch", "Overwrite “x” and Lose 2 Commits?", "Overwrite Branch", "Cancel"
- Access: Return does nothing in the alert, so commits are never lost by accident; Escape cancels
Status: done

### S-071 Commit counts, fetch state and new-commits dot in the toolbar
As the user, I see how many commits wait to be pulled or pushed, and when the remote has something new to fetch, without opening a sheet.
Ref: ViewModels/Repository.cs (`AutoFetchOnUIThread`), ViewModels/Preferences.cs (`EnableAutoFetch`, `AutoFetchInterval`)
Swift: `Sources/CairnMac/ContentView.swift`, `Sources/CairnMac/RepoModel+AutoFetch.swift`, `Sources/GitCore/RemoteHeads.swift`, `Sources/GitCore/FetchCommand.swift`
Depends: S-007, S-042
Screens: history, settings-git
Acceptance:
- [snap] Pull and Push show the count beside the icon; at zero only the icon.
- [self] Fetch shows a spinner while it runs and a checkmark for two seconds after it worked.
- [unit] The check (`git ls-remote`) sees new commits without downloading them or moving a ref, and follows the remote's refspecs.
- [self] The repository on screen is checked soon after it opens and then every 10 minutes. New commits on any branch put a dot on Fetch; any fetch or pull of them clears it.
- [self] With the dot, a click fetches right away. Without it, a click opens the Fetch sheet; ⌘↓ always does.
- [self] Settings > Git: check (default), fetch in the background, or do nothing, and the interval.
- [unit] Check in Background in a remote's menu leaves that remote out (`remote.<name>.disableautofetch`, shared with SourceGit).
- [unit] Background work never opens a password dialog.
UX:
- States: a background check or fetch that fails shows nothing; the Command Log has the reason. Opening a sheet stops it
- Access: VoiceOver reads "Push, 4 commits" and "Fetch, new commits available"
Status: done

### S-072 Skip the Fetch sheet
As the user, I save what I chose in the Fetch sheet for a repository, so Fetch runs right away next time.
Swift: `Sources/CairnMac/FetchSheet.swift`, `Sources/CairnMac/RepositorySettingsView.swift`, `Sources/CairnMac/RepoModel+AutoFetch.swift`
Depends: S-044, S-071
Screens: fetch-sheet, settings-repositories-repository
Acceptance:
- [unit] The options are saved per repository (`RepoUIState.savedFetch`).
- [self] With saved options the button, ⌘↓, the menu and the palette fetch without a sheet; Option-click opens it.
- [self] The options are saved only when the fetch worked. Turning the toggle off and fetching forgets them.
- [self] When the saved remote was renamed or deleted, Fetch asks again.
- [self] The dot only counts the remotes that a click would fetch.
UX:
- Surface: a toggle in the Fetch sheet; the Fetch section in Settings > Repositories
- Words: "Save these options and skip this sheet", "Skip the Fetch sheet"
Status: done

### S-074 Repository settings inside Settings
As the user, I change any repository's settings in the Settings window, without opening it first.
Ref: ViewModels/RepositoryConfigure.cs (there a dialog for the open repository)
Swift: `Sources/CairnMac/RepositorySettingsView.swift`, `Sources/CairnMac/RepositorySettingsModel.swift`, `Sources/CairnMac/SettingsView.swift`
Depends: S-044, S-072
Screens: settings-repositories, settings-repositories-repository, settings-repositories-issue-trackers, settings-repositories-templates
Acceptance:
- [self] Settings > Repositories lists open repositories, then recent ones. One whose folder is gone can't be opened.
- [self] Changes apply right away and are kept, whether the repository has a tab or not; an open tab never writes old values back.
- [e2e] Repository > Repository Settings… opens the Settings window on the current repository.
- [snap] The four pages in light and dark.
UX:
- Flow: Command-comma > Repositories > a row, or Repository > Repository Settings… -> change -> saved. Back returns to the list
- Surface: a page of the Settings window (people come back to it, and it does not block the repository)
- States: "No Repositories"; "Folder not found"; git errors show at the top of the page
- Words: "Remove “GitHub”?" with "Remove Rule", "Remove Template" and "Cancel"
- Access: text fields save on Return, or when focus leaves them
Status: done

### S-075 Search in Settings
As the user, I type what I am looking for in the Settings sidebar and land on that setting.
Ref: macOS System Settings (not in C#)
Swift: `Sources/CairnMac/SettingsSearch.swift`, `Sources/CairnMac/SettingsView.swift`, `Sources/CairnMac/UI/SidebarSearchField.swift`
Depends: S-042, S-074
Screens: settings-appearance, settings-git, settings-tools, settings-repositories, settings-search-tool, settings-search-fetch, settings-search-zzz
Acceptance:
- [self] Every word typed must match the label, page, section or a keyword: "dark mode" finds Theme.
- [snap] A result opens its page, scrolls to the setting and outlines its row for two seconds.
- [snap] Results include repositories, and the settings of the repository on screen or in the active tab.
- [snap] Pages: Appearance (everything visual), Git (identity, hosting accounts, fetch, clone), Tools (merge tool, Open In, `cairn`), Repositories.
UX:
- Flow: Command-comma > type, or Command-F -> Return opens the first result, a click any other -> setting highlighted. Clearing the field brings the pages back
- Surface: search field on top of the sidebar, as in System Settings. It replaces "Filter repositories"
- States: "No Results for …"; with no repository open, a repository setting leads to the list
- Words: a result reads like the label on the page, with "Page › Section" below
- Access: results read as one phrase; the highlight fades and does not move
Status: done

## M8 Daily-use gaps (0.4)

Also in this milestone: the CRLF criterion of S-060, S-061 and S-062 (below, under SourceGit Parity Follow-ups).

### S-073 Resolve conflicts in the app
Commits made before the merge into `main` call this story S-071 or S-072.
As the user, I pick Mine, Theirs, both or single lines for each conflict in a file, see the result, and stage it, without an external merge tool.
Ref: ViewModels/MergeConflictEditor.cs, Views/MergeConflictEditor.axaml(.cs), Models/Conflict.cs, ViewModels/Conflict.cs
Swift: `Sources/GitCore/ConflictEditor.swift`, `Sources/CairnMac/ConflictEditorSheet.swift`, `Sources/CairnMac/ConflictDetailView.swift`, `Sources/CairnMac/LocalChangesView.swift`
Depends: S-026
Screens: working-copy-conflict, conflict-editor-sheet, conflict-editor-resolved-sheet, conflict-editor-lines-sheet
Acceptance:
- [unit] Each conflict takes Mine, Theirs, both with Mine first, or both with Theirs first; several conflicts in one file are independent.
- [unit] Single lines can be taken from either side. They keep their order within the side, one side comes first, and the order can be swapped. With no line left the conflict is unresolved again. SourceGit only takes whole sides.
- [self] Clicking a line's checkbox puts it in the result or takes it out, ⌘Z undoes the last change, and the saved file has exactly the ticked lines.
- [unit] Every byte outside the conflicts and every byte of a chosen side is kept: CRLF, mixed line endings, UTF-8 BOM, and text that is not UTF-8.
- [unit] A file without a newline at its end keeps it that way when the chosen side has none.
- [unit] diff3 and zdiff3 markers, longer nested markers, and the `conflict-marker-size` attribute are read; the base never reaches the result.
- [unit] Saving is refused, and the file left alone, while a conflict is unresolved, when the file changed on disk, or when it is not a regular text file with complete markers.
- [unit] Saving keeps the file's permissions, stages the exact path, and can be tried again when only staging failed.
- [unit] Mine and Theirs name the right commits during a merge, rebase, cherry-pick, revert, patch and stash.
- [self] Closing with choices made asks first. Reload replaces a file that changed on disk.
- [snap] `conflict-editor-sheet`, `conflict-editor-resolved-sheet` and `conflict-editor-lines-sheet` in light and dark.
UX:
- Flow: select a conflicted file -> Resolve Conflicts… (card, context menu) -> Use Mine / Use Theirs / Use Both per conflict, or tick single lines, ⌘↓ ⌘↑ to move -> Save and Stage -> sheet closes, file is in Staged. Clear per conflict; ⌘Z undoes the last change; Escape cancels
- Surface: sheet (one task that must finish or cancel before going on), sized like Blame and Compare
- States: "2 of 3 conflicts left" / "All conflicts resolved"; single lines picked: warning "1 line left out" in that conflict's Result header, saving stays possible; changed on disk: warning with Reload; not editable: what is wrong, plus the merge tool; no markers left: Save and Stage marks it resolved
- Words: "Resolve Conflicts…", "Mine", "Theirs", "Result", "Use Mine", "Use Theirs", "Use Both", "Mine First", "Theirs First", "Swap Order", "Clear", "Save and Stage", "Discard Your Choices?"
- Access: ⌥⌘← Use Mine, ⌥⌘→ Use Theirs, both on the current conflict; ⌘Z Undo; VoiceOver "Use line 16 of Mine: …" on each checkbox; every state is written out, not only colored
Status: done

## M9 Commit and history gaps (0.4.1)

Goal: close the gaps with SourceGit v2026.25 that send people back to the terminal or to SourceGit. Found by comparing menus, commands and settings on 2026-12-17.
Order: S-076, S-077, the LFS criterion of S-060 (below, under SourceGit Parity Follow-ups), S-078, S-079, S-080, S-081.

### S-076 Commit options: sign-off, skip hooks, reset author
As the user, I commit with a Signed-off-by line, skip the commit hooks, or take over authorship when amending, without the terminal.
Ref: ViewModels/WorkingCopy.cs, Commands/Commit.cs, Models/RepositoryUIStates.cs (`EnableSignOffForCommit`, `NoVerifyOnCommit`), Views/WorkingCopy.axaml
Swift: `Sources/GitCore/CommitCommand.swift` (arguments exist, the app does not pass them), `Sources/CairnMac/CommitBox.swift`, `Sources/CairnMac/RepoModel+LocalChanges.swift`
Screens: working-copy-options
Acceptance:
- [unit] Sign-off and skip hooks are saved per repository and survive a restart; both are off by default.
- [unit] Reset author is offered only with Amend on, and turns off when Amend turns off.
- [unit] A commit made with sign-off has the trailer; one made with skip hooks succeeds where a failing pre-commit hook stops a normal commit.
- [unit] The options apply to every way to commit: the button, Commit with Auto-Stage, and Commit and Push.
- [snap] While hooks are skipped, the commit box says so in words.
UX:
- Flow: Local Changes > Options (beside Amend) > Sign Off / Skip Hooks / Reset Author -> a line above the buttons says what is on -> Commit; the same menu turns it off
- Surface: menu in the commit box (changes a value on something on screen)
- States: nothing on, no line; hooks skipped, the line has a warning icon; Reset Author is listed only with Amend on
- Words: "Options", "Sign Off", "Skip Hooks", "Reset Author", "Skips hooks", "Adds Signed-off-by", "Makes you the author"
- Access: the line is text with an icon, not only color
Differences from SourceGit: one menu plus a line in words instead of three check boxes, and "Skip Hooks" instead of "No-Verify".
Status: done

### S-077 New branch from a stash
As the user, I turn a stash into a branch when it no longer applies to where I am.
Ref: ViewModels/CheckoutBranchFromStash.cs, Commands/Stash.cs
Swift: `Sources/GitCore/StashCommand.swift`, `Sources/CairnMac/BranchFromStashSheet.swift`, `Sources/CairnMac/StashesView.swift`
Depends: S-023
Screens: stashes, stash-branch-sheet
Acceptance:
- [unit] `git stash branch` checks out the new branch with the changes and removes the stash.
- [unit] Invalid names and names of existing branches are refused before git runs.
- [self] If git refuses, for example because local changes are in the way, the stash is still there and the error is shown.
- [snap] `stash-branch-sheet` in light and dark.
UX:
- Flow: Stashes > context menu > Create Branch… -> type a name -> Return creates and closes; Escape cancels
- Surface: sheet (one short task that must finish or cancel)
- States: a bad or taken name is named in the sheet and Create stays off; git's error stays in the sheet, with the stash kept
- Words: "Create Branch…", "Create Branch from Stash", "The stash is removed once its changes are on the new branch."
- Access: keyboard only once the sheet is open; the same words are read by VoiceOver
Differences from SourceGit: its sheet closes when git refuses; this one stays open with the error.
Status: done

### S-078 More or fewer context lines in a diff
As the user, I show more lines around a change, or the whole file, without leaving the diff.
Ref: ViewModels/DiffContext.cs (`IncrUnified`, `DecrUnified`, `UseFullTextDiff`), Views/DiffView.axaml
Swift: `Sources/GitCore/DiffContext.swift`, `Sources/CairnMac/DiffView.swift`
Screens: diff-all-lines, diff-all-lines-side-by-side, diff-context-popover
Acceptance:
- [unit] More and fewer change the count by one and never go below 4; Show All Lines shows the whole file and is remembered.
- [unit] Staging, unstaging and discarding hunks and lines give the same result at any context size, whole file included.
- [self] The diff keeps its place when the count changes.
- [snap] A diff with all lines shown, unified and side by side.
UX:
- Flow: diff header > lines button -> popover with a stepper and Show All Lines -> the diff changes behind it; Escape closes. ⌃⌘= and ⌃⌘- step from the keyboard; View menu has all three
- Surface: popover (two related choices tied to one control, changed while watching the result)
- States: the stepper is off while all lines are shown; a diff that is too large keeps the button, so all lines can be turned off there
- Words: "Lines Around Changes", "6 lines around changes", "Show All Lines", "Show More Lines in Diff", "Show Fewer Lines in Diff"
- Access: menu commands with shortcuts; the first change on screen stays at its height
Differences from SourceGit: hunks are cut where they end with 4 lines of context, also when all lines are shown, so Stage Hunk and Next Hunk never take in a change further away. With all lines shown, a file opens at its first change.
Status: done

### S-079 Act on several commits in History
As the user, I select several commits and cherry-pick, merge, squash, save or copy them together.
Ref: Views/Histories.axaml.cs (`CreateContextMenuForMultipleCommits`), ViewModels/CherryPick.cs, ViewModels/MergeMultiple.cs, Commands/Merge.cs
Swift: `Sources/CairnMac/HistoryView.swift`, `Sources/CairnMac/CherryPickRevertSheets.swift` (takes a list already), `Sources/CairnMac/InteractiveRebaseSheet.swift`
Screens: history-several, merge-commits-sheet, squash-sheet
Acceptance:
- [self] Command-click and Shift-click select several commits; arrow keys, the detail pane and double-click work as before for one.
- [unit] Cherry-pick is offered only without merge commits, and applies the oldest commit first whatever the click order.
- [unit] Merge is offered only when no selected commit is already in the current branch.
- [unit] Save as Patch writes one numbered file per commit; copying SHAs, subjects or messages keeps History order.
- [unit] Squash is offered only for consecutive commits of the current branch without merges, and opens the Interactive Rebase sheet with them set to squash. Nothing is rewritten before the user confirms there. SourceGit only squashes a commit into its parent.
- [self] Reloading keeps the selection and drops commits that are gone.
UX:
- Flow: ⌘-click, ⇧-click or ⇧↓/⇧↑ in History -> right-click a selected commit, or Actions in the detail pane -> the existing sheet for the action; a click or an arrow key goes back to one commit
- Surface: context menu and the detail pane (acts on the selection); Merge is a sheet (one task to finish or cancel)
- States: "3 Commits Selected"; an action that does not apply is not listed; two commits can also be compared; a refused merge keeps the sheet open with git's error
- Words: "Cherry-Pick 3 Commits…", "Merge 3 Commits…", "Squash 3 Commits…", "Save as Patches…", "Copy SHAs"
- Look: neighbouring selected rows share one rectangle
- Access: selected rows have the selected trait; VoiceOver action "Add to or Remove from Selection"
Differences from SourceGit: patches are numbered from 0001, oldest first, so `git am *.patch` applies them in order (C# gives the newest 0000). Two commits show the same pane as more, with "Compare Commits" in the menu. A selection of more than 20 commits survives a reload. Squash is also left out when a merge is above the commits, because the rebase would flatten it. After a cherry-pick without committing, the joined message goes into the commit box, not `MERGE_MSG`.
Status: done

### S-080 Reuse a recent commit message
As the user, I pick one of my last commit messages instead of typing it again.
Ref: Models/RepositoryUIStates.cs (`AddRecentCommitMessage`), ViewModels/WorkingCopy.cs, Views/CommitMessageToolBox.axaml.cs
Swift: `Sources/CairnMac/CommitBox.swift`
Screens: working-copy-recent
Acceptance:
- [unit] The last 10 messages are kept per repository, newest first; a repeated message moves to the top.
- [unit] A message is kept even when the commit fails, so a hook failure does not lose it.
- [self] Picking a message fills the box. If the box holds other text, that text can be brought back with ⌘Z.
- [self] Clear History asks first.
UX:
- Flow: the clock button (Recent) in the commit box header -> pick a message -> it replaces the text and the editor has focus; ⌘Z brings the old text back
- Surface: menu beside Templates (fills one value on screen); "Clear Recent Messages…" opens a confirmation (cannot be undone)
- States: no messages yet, the menu is dimmed and its tooltip says why; long messages are cut to one line with the full text in a tooltip
- Words: "Recent", "Clear Recent Messages…", "Clear Recent Messages?" with "Clear" and "Cancel"
- Access: labelled "Recent commit messages"; keyboard through the menu
Differences from SourceGit: using a message can be undone, and the menu is called Recent because History means the commit list here.
Status: done

### S-081 See which branches and tags contain a commit
As the user, I check whether a commit reached a branch or a release.
Ref: Commands/QueryRefsContainsCommit.cs, Views/CommitRelationTracking.axaml(.cs)
Swift: `Sources/GitCore/CommitDetail.swift`, `Sources/CairnMac/CommitDetailView.swift`
Screens: commit-contained-popover, commit-contained-none-popover, commit-contained-loading-popover
Acceptance:
- [unit] `git for-each-ref --contains` output becomes local branches, remote branches and tags; remote `HEAD` refs are left out.
- [self] It runs only when asked, and a late result never shows for another commit.
- [snap] Loading, none found, and a long list (hundreds of refs) that scrolls.
UX:
- Flow: commit Info > "Show Branches and Tags" -> popover with the list; Escape, a click outside or another commit closes it
- Surface: popover (details tied to one control)
- States: "Looking up branches and tags…"; "No branch or tag contains this commit."; git's error; long lists scroll, long names are cut in the middle with the full name in a tooltip
- Words: "Contained in", "Show Branches and Tags", "Local Branches (2)", "Remote Branches (2)", "Tags (300)"
- Access: groups have headings; kinds differ by icon and heading, not only color
Differences from SourceGit: refs are grouped with counts, and an error is shown instead of an empty list.
Status: done

## M10 First release (0.5.0)

### S-082 Many branches and tags on one commit
As the user, I can read the subject of a commit and find any of its branches and tags, however many it has.
Swift: `Sources/CairnMac/CommitHistoryRow.swift`, `Sources/CairnMac/RefListView.swift`
Acceptance:
- [snap] A row shows at most three refs, fewer when the window is narrow, then "+N"; the subject always keeps its space.
- [snap] "+N" lists all refs by kind, with a filter above 12.
- VoiceOver reads the first three refs and how many more there are, not all of them.
UX:
- Flow: click "+N" -> type to filter -> double-click a ref to check it out, or Escape closes
- Surface: popover (details tied to one control)
- States: "No branch or tag matches the filter."
- Words: "+N", tooltip "Show all N branches and tags on this commit", "Filter branches and tags…"
- Access: "+N" is a button named "Show All Branches and Tags"
Screens: history-many-refs, history-all-refs-popover
Status: done

### S-083 About page
As the user, I can see which version I have and where Cairn lives.
Swift: `Sources/CairnMac/AboutSettings.swift`, `Sources/GitCore/AppInfo.swift`
Acceptance:
- [snap] Settings > About shows the version, build, "Alpha", updates, and links to GitHub, release notes, license and SourceGit.
UX:
- Flow: Command-Comma > About, or search "version"
- Surface: Settings page (a place people come back to)
- Words: "Version 0.5.0 (build)", "Release Notes"
- Access: the version can be selected and copied
Screens: settings-about
Status: done

### S-084 Report a bug
As the user, I can report a bug without looking up versions.
Swift: `Sources/CairnMac/AboutSettings.swift`, `Sources/GitCore/AppInfo.swift`, `.github/ISSUE_TEMPLATE/bug_report.yml`
Acceptance:
- [unit] The link fills in every field of the issue form, whatever characters the text has.
- [snap] The page shows what is included: versions of Cairn, macOS and git, nothing about repositories.
UX:
- Flow: Help > Report a Bug…, or Settings > Report a Bug -> title, what happened -> "Continue on GitHub" -> send it there
- Surface: Settings page
- States: no title disables the button; "The description is too long for a link. Shorten it, or add the rest on GitHub."
- Words: "Report a Bug", "What happened?", "Included in the Report", "Continue on GitHub"
- Access: the error has an icon and words
Why not sent from inside the app: that needs a GitHub token in every copy of Cairn, which anyone could take out and use.
Screens: settings-reportBug
Status: done

### S-085 Updates and Homebrew
As the user, I can install Cairn with Homebrew and get new versions from inside the app.
Swift: `Sources/CairnMac/AppUpdater.swift`, `tools/release.sh`, `packaging/cairn.rb.in`, `docs/RELEASING.md`
Acceptance:
- Cairn > Check for Updates… and Settings > About check, download and install, with Sparkle.
- A changed or unsigned update is refused.
- A copy built from source never updates itself and says so.
- `tools/release.sh` makes the zip, the signed feed and the cask; `--publish` refuses while the repository is private.
UX:
- Flow: Sparkle asks once whether to check by itself -> a new version shows its release notes -> install and relaunch
- Surface: Sparkle's own windows; switches in Settings > About
- States: "Not checked yet", "Last checked …", "This copy was built from source, so it does not update itself."
Status: done, waits for the first public release

### S-090 Local Changes and commit details as one system
As the user, I read file lists and diffs the same way in Local Changes and in a commit, and file names are never hidden behind their folders.
Swift: `Sources/CairnMac/UI/FilePaneKit.swift`, `LocalChangesView.swift`, `CommitBox.swift`, `CommitDetailView.swift`, `RevisionFilesView.swift`, `DiffView.swift`, `LFSDiffView.swift`, `Sources/GitCore/FileTitle.swift`
Screens: working-copy-many, working-copy-several, working-copy-clean, working-copy-conflict, commit-changes, commit-changes-binary, diff-lfs, revision-files
Acceptance:
- [unit] A file title is its name first, then its folder; a renamed file shows its old name, with both full paths in the tooltip.
- [unit] A size change reads `1.5 MB → 2.9 MB (+1.4 MB)`, for binary files and Git LFS objects alike.
- [snap] Headers on both sides of a split are the same height and their dividers meet. The header stays at the top for text, binary, submodule, image and Git LFS files.
- [snap] The file list starts at 320 pt on every page and keeps that width when the selection or the tab changes.
- [snap] Clean repository, nothing staged, no match and several files selected each say so in words.
- [self] Menu shortcuts and the Files tree clicks and arrow keys still work. Context menus, drag and drop and VoiceOver actions are the ones from before.
UX:
- Flow: Local Changes > filter or switch list/tree for both lists -> select files -> Stage, double-click, drag or ⌘⌥S -> write the message -> Commit
- Surface: inline, in the panes that were already there
- States: "No Local Changes"; "Stage files to include them in the next commit."; "All changes are staged."; "No matching files"; "3 Files Selected"; "Binary File" and "Git LFS Object Changed" with the size change
- Words: "Stage", "Stage All", "Unstage", "Unstage All", "Commit Message", "Describe your changes", "Show details beside the commit list"
- Access: icon buttons have a label and a tooltip; a conflict is an icon and the word "Conflict"; status letters stay readable on the accent selection
Differences from SourceGit: text buttons for staging instead of arrows, and names before folders.
Status: done

### S-091 Repository list that is easy to scan
As the user, I find a repository on the welcome page by its branch or when I last opened it, and worktrees sit under the repository they belong to.
Swift: `Sources/GitCore/RepositoryHead.swift`, `Sources/GitCore/RecentRepositories.swift` (`lastOpened`), `Sources/GitCore/RepositoryGroups.swift` (`recent`, sort by name), `Sources/CairnMac/RepoModel+Groups.swift`, `Sources/CairnMac/WelcomeView.swift`
Screens: welcome
Acceptance:
- [unit] The branch and the main repository of a worktree come from `.git` and `HEAD` without running git; a detached HEAD shows the short commit id.
- [unit] Opening a repository stamps when it was opened; Recent lists the 5 most recently opened, newest first.
- [unit] Groups, then repositories, are sorted by name.
- [snap] Each row shows the current branch and when it was last opened, in columns on a page up to 960 pt wide.
- [self] A worktree whose main repository is listed shows under it, titled by its branch, and not again at the top level.
UX:
- Flow: New Tab -> Recent (when the list has more than 5) or All Repositories -> click or Return opens
- Surface: inline, in the existing list
- States: Recent is hidden while filtering and when it would repeat the whole list; entries saved before this have no date until opened again
- Words: "Recent", "All Repositories", "Worktree of <repository>", tooltips "Current branch", "Detached at <id>", "Last opened <date>"
- Access: the row's VoiceOver label reads name, branch or "worktree", when it was opened, and the path
Differences from SourceGit: C# shows name and path only, in the order of the saved list.
Status: done

### S-092 Repository icons that say what a row is
As the user, I tell a repository, a worktree and a submodule apart at a glance on the welcome page, and I can point a missing repository at its new folder.
Swift: `Sources/CairnMac/WelcomeView.swift`, `Sources/GitCore/RepositoryHead.swift`
Screens: welcome
Acceptance:
- [unit] A row is a repository, a linked worktree (`.git/worktrees/`) or a submodule (`.git/modules/`), read from `.git`.
- [snap] Each kind has its own icon; a group can give its repositories one color (shown as a colored initial or tint).
- [snap] A missing folder keeps the warning icon and the words "Folder not found".
- [self] "Locate…" in a missing repository's context menu picks a folder, keeps the name and group, and the row works again.
UX:
- Flow: right-click a missing repository -> Locate… -> choose its folder -> the row updates in place
- Surface: inline icon; Locate… opens the standard folder picker
- Words: "Locate…", tooltips "Repository", "Worktree of <repository>", "Submodule of <repository>"
- Access: the kind is in the VoiceOver label, never only in the icon or its color
Status: todo

### S-093 Recover Lost Work
As the user of a beta Git client, I get back work that an action in Cairn removed: discarded changes, a reset, a deleted branch or stash, a force push, a removed worktree.
Swift: `Sources/GitCore/Recovery.swift` (`RecoveryPlan`, `RecoveryStore`), `Sources/GitCore/Git.swift` (hook), `Sources/GitCore/DiscardCommand.swift`, `Sources/CairnMac/RecoverySheet.swift`, `Sources/CairnMac/RepoModel+Recovery.swift`, `Sources/CairnMac/SettingsView.swift` (`RecoverySettings`)
Screens: recover-sheet, recover-empty, discard-sheet
Acceptance:
- [unit] Every git command is checked before it runs; discard, restore --worktree, reset --hard, clean, forced checkout, abort, branch -d/-D/-f, checkout -B, stash drop/clear, worktree remove -f, force push and push --delete save a copy first (`RecoveryPlan.parse`).
- [unit] Copies live in one hidden bare repository per repository under Application Support (`Snapshots/<hash>.git`), shared by its worktrees; nothing is written to the user's `.git`.
- [unit] Gitignored files are never saved; files over 50 MB are left out and listed; LFS filters are off so the real bytes are kept.
- [unit] A copy survives `reflog expire --expire=now` and `gc --prune=now` in the repository: what its branches and tags do not reach is packed into the store at once.
- [unit] Restore writes files into the worktree without touching its index or HEAD, and saves what it replaces first; a deleted branch comes back at its commit, a dropped stash back on the stash list.
- [unit] Copies older than the retention (1, 3, 7 or 14 days) are deleted, then the oldest while a store is over 1 GB; a store whose repository is gone is deleted when it has no copies left.
- [snap] Recover Lost Work shows copies by day, the saved files compared with the disk now, Restore File, Restore All, Recreate Branch or Restore Stash, and what is not covered.
- [snap] The Discard and Remove Worktree sheets say a copy is kept, for how long, and what is left out.
- [self] When a copy cannot be saved within 5 seconds, an alert asks whether to go on without one.
UX:
- Flow: discard -> toast "Copy Saved" with Undo (files) or Recover… (branches, stashes) -> or Repository > Recover Lost Work… (⌥⌘Z), ⌘K, the clock button in the Local Changes filter bar, or the empty Local Changes page -> pick a copy -> Restore -> toast "N Files Restored"; Done or Escape closes
- Surface: sheet (one task that finishes before going on), toast for the immediate Undo, alert only when no copy could be saved
- States: empty "No Saved Copies" saying when copies are made; off "Recover Lost Work Is Off" with Turn On; a copy with files left out shows a warning icon and lists them; a removed worktree's copy says Restore goes into this worktree; a copy of files identical to the disk shows "No Text Changes"
- Words: "Recover Lost Work", "Copy Saved", "Restore File", "Restore All N Files", "Restore Staged Version", "Recreate Branch", "Create Branch", "Restore Stash", "Delete Copies…", "Continue Without a Copy?"; tooltips "Get back changes you discarded in Cairn (⌥⌘Z)", "Write every saved file over the one on disk. A copy of what they replace is saved first."
- Access: the timeline rows read title, time, worktree and branch; "Some files not saved" is a label, not only a yellow icon; every action is a button or context-menu item
Not covered (said in the sheet footer and in Settings): gitignored files, files over 50 MB, what is inside submodules, the state of a rebase or merge that was aborted (its files are kept), and anything done outside Cairn.
Differences from SourceGit: not in C#.
Status: done

### S-093a New Tab sheet
As the user, I open another repository from a sheet over the one I am working in, without an empty tab.
Swift: `Sources/CairnMac/NewTabSheet.swift`, `Sources/CairnMac/WelcomeView.swift` (`onCancel`), `Sources/CairnMac/LauncherModel.swift` (`requestNewTab`, `LauncherSheet.newTab`)
Screens: new-tab-sheet, welcome
Acceptance:
- [snap] ⌘T and + over a repository open the New Tab sheet with the filter, Recent and All Repositories; Organize is left out.
- [snap] The list looks like the branch sidebar: collapsible Recent and All Repositories headers with counts, one-line rows with the branch (or "Worktree of …") under the name and the path in the tooltip.
- [self] A single click or Return opens the repository in a new tab, or switches to its tab when it is already open; Clone Repository… and Open Repository… close the sheet first.
- [self] With no repository open, the welcome page stays the window's content and ⌘T focuses its filter.
UX:
- Flow: ⌘T, File > New Tab…, tab bar + -> filter has focus -> one click or Return opens in a new tab -> Escape (or Cancel) closes
- Surface: sheet in `SheetShell` like the other dialogs, list in a `SheetSection` card (one short task that must finish or cancel before going on); the welcome page stays when no tab is open (a place people come back to)
- States: empty list shows "No Repositories" with Open, Clone and Scan Folder; Escape first clears a typed filter
- Words: "New Tab", "Click a repository to open it in a new tab", footer "Clone Repository…", "Open Repository…", "Cancel", tooltip "Open a repository in a new tab (⌘T)"
- Access: Return opens, Escape cancels; the list rows keep their VoiceOver labels
Differences from SourceGit: C# adds a tab that shows the Welcome page.
Status: in progress (the [self] lines have no self-test yet)

## M11 Context menus

### S-094 Context menu parity
As the user, I right-click anything in Cairn (a branch, commit, file, diff line, tag, remote, submodule, tab or repository) and find the action I would find in SourceGit, with the same name for the same action everywhere.
Ref: `src/Views/BranchTree.axaml.cs`, `Histories.axaml.cs`, `TextDiffView.axaml.cs`, `Compare.axaml.cs`, `RevisionCompare.axaml.cs`, `CommitDetail.axaml.cs`, `TagsView.axaml.cs`, `SubmodulesView.axaml.cs`, `LauncherTabBar.axaml.cs`, `Welcome.axaml.cs`, `StashesPage.axaml.cs`, `CommitBaseInfo.axaml.cs`; view models `FetchInto.cs`, `PushRevision.cs`, `CheckoutAsWorktree.cs`, `ResetWithoutCheckout.cs`, `ChangeSubmoduleUrl.cs`, `SetSubmoduleBranch.cs`, `DeinitSubmodule.cs`, `DeleteMultipleTags.cs`, `SetUpstream.cs`
Swift: `Sources/CairnMac/SidebarRows.swift` (`BranchMenu`, remote, submodule rows), `SidebarView.swift` (tags), `HistoryView.swift` (`CommitRowMenu`), `DiffView.swift`, `CompareSheet.swift`, `CommitDetailView.swift` (`fileChangeContextMenu`, info header), `StashesView.swift`, `RepoTabBar.swift`, `WelcomeView.swift`, `InteractiveRebaseSheet.swift`; git commands in `Sources/GitCore/` with the same arguments as C#
Screens: history, branch-sidebar, commit-detail, compare-sheet, diff, stashes, welcome, tab-bar

Slice A: branches, commits, diff, Compare, commit detail files
- [unit] A local branch that is not current and is behind its upstream offers "Fast-Forward to <upstream>"; with no worktree on it, it moves without a checkout (C# `BranchCM.FastForward`). A branch checked out in another worktree does not offer it.
- [unit] "Fetch <upstream> into <branch>" fetches the upstream straight into a local branch that is not current (C# `FetchInto`).
- [self] A local branch that is not current offers "Push…", which opens the Push sheet with that branch as the source.
- [self] A local branch that is not checked out anywhere offers "Checkout as Worktree…", which opens Add Worktree with the branch filled in. Remote branches offer it too and create a tracking branch (C# `CheckoutRemoteBranchAsWorktree`).
- [self] A remote branch menu leaves out Rename and Set Upstream and starts with Checkout…, then Merge and Rebase, then Compare, then Copy.
- [self] A commit on the current branch offers "Reword…", "Squash into Parent…", "Fixup into Parent…" and "Drop…". Each opens the Interactive Rebase sheet from its parent (Squash and Fixup from the grandparent, so the parent they join is listed) with that step already set on the commit; Start runs it, Cancel changes nothing. The root commit and merge commits offer none of them; Squash and Fixup also need a parent that is loaded, not a merge and not the root.
- [unit] A commit that the current branch's upstream does not contain offers "Push up to Here…", which pushes `<sha>:<upstream branch>` after a confirmation (C# `PushRevision`).
- [self] The commit menu is grouped with dividers in this order: New Branch/Tag, Checkout, Compare, Apply (Cherry-Pick, Revert), Rewrite (Reset, Rebase, Interactive Rebase, the four quick steps), Push up to Here, Save as Patch and Export Archive, Bisect, Custom Actions, Copy.
- [self] Right-clicking selected lines in the diff offers "Copy" and "Copy as Patch". Copy as Patch puts a patch that `git apply --check` accepts on the clipboard. With nothing selected, the line under the pointer is used.
- [self] Files in the Compare sheet have a context menu: Open File, Show in Finder, "Reset File to <revision>", Save as Patch…, Copy Relative Path and Copy Full Path. Reset is disabled when one side is the working tree.
- [self] Files in the commit detail pane add Quick Look, "Restore from Parent Revision" (not for added files), Save as Patch… (keeps renames), and Custom Actions with file scope, next to the items they have today.

Slice B: tags, remotes, submodules, tabs, Welcome, stashes, commit info
- [self] A tag offers "Merge into <current>…" (the Merge sheet titled Merge Tag) and Custom Actions.
- [self] A remote offers the S-071 toggle "Check in Background" / "Fetch in Background" (already there before S-094; it writes `remote.<name>.disableautofetch`).
- [self] A remote offers "Set Push URL…".
- [self] A submodule offers Copy Path, Set URL…, Set Branch…, Deinit… and History (opens File History on the submodule path).
- [self] A tab offers "Close Tabs to the Right" (disabled on the last tab) and "Copy Path".
- [self] A repository on the Welcome page offers "Open in Terminal" and "Copy Path"; a group offers "Open All" (opens each repository as a tab).
- [self] A stash offers "Save as Patch…" (tracked changes; untracked files are left out); a file inside a stash offers "Restore This File…", which asks, then writes that file into the worktree (C# `StashCM.ApplyFileChanges`).
- [self] Right-clicking the author or committer in the commit info offers "Copy Name", "Copy Email" and "Copy Name and Email".

Both slices, naming:
- [unit] `menusUseGlossaryNames` (`Tests/GitCoreTests/ContextMenuParityTests.swift`) fails on "Create Branch…", "Create Tag…", "Reveal in Finder" or "Copy Branch Name" in a button.
- [e2e] `tools/e2e-test.sh` right-clicks a History row in the test app and checks the real menu has New Branch…, New Tag…, Reword…, Squash into Parent…, Fixup into Parent… and Drop….
- [self] Every "make a branch from here" item is "New Branch…" (and "New Tag…" for tags); every Finder item is "Show in Finder", the Repository menu too; branch and tag both use "Copy Name"; the Welcome row's "Open Repository" has no ellipsis, as it asks nothing.
UX:
- Flow: right-click (or Control-click, or the Menu key) on a row -> pick an item -> no input: it runs and a toast says what happened; needs input (…): its sheet opens prefilled -> Return confirms, Escape cancels
- Surface: context menu (actions on the item under the pointer); the sheets that already exist for input (Push, Add Worktree, Interactive Rebase, Merge, Delete); a confirmation alert for Push up to Here, Deinit… and Restore This File…; a one-field alert for Set Push URL…, Set URL… and Set Branch…
- States: an item that cannot run right now is disabled, not hidden, when people expect it there (Close Tabs to the Right on the last tab, Reset File with the working tree); an item that never applies to this kind of row is left out (Rename on a remote branch); a running fetch or push shows the toolbar progress the existing commands use; failures go to the existing error toast with git's message
- Words: "Fast-Forward to origin/main", "Fetch origin/main into main", "Push…", "Checkout as Worktree…", "Reword…", "Squash into Parent…", "Fixup into Parent…", "Drop…", "Push up to Here…", "Copy", "Copy as Patch", "Reset File to <short sha>", "Restore from Parent Revision", "Merge into main…", "Set Push URL…", "Set URL…", "Set Branch…", "Deinit…", "Close Tabs to the Right", "Copy Path", "Open in Terminal", "Open All", "Restore This File…", "Copy Name", "Copy Email", "Copy Name and Email"; confirmations "Push abc1234 to origin/main?" with "Push" and "Cancel", "Deinit <path>?" with "Deinit" and "Cancel", "Restore <file> from the Stash?" with "Restore" and "Cancel"
- Access: every item is a SwiftUI menu item, so VoiceOver reads its title (keyboard opening of menus and VoiceOver custom actions: S-094a)
Differences from SourceGit: no Pin Branch, Edit Description or AI commit message; the quick rebase steps open the Interactive Rebase sheet as in C#; Cairn keeps Copy Short SHA, Copy SHA and Subject, Pop and Bisect, which C# does not have in these menus.
Status: done

### S-094a Context menu parity, the rest
As the user, I can act on several tags at once and reach the new menu actions without a mouse.
Ref: `src/Views/TagsView.axaml.cs` (`TagCM.CompareTwo`, `TagCM.DeleteMultiple`), `ViewModels/DeleteMultipleTags.cs`
Swift: `Sources/CairnMac/SidebarView.swift`, `Sources/CairnMac/TagSheets.swift`, `Sources/CairnMac/DiffBodies.swift`
Acceptance:
- [self] Tags can be selected together; with two selected the menu offers "Compare", with more "Delete N Tags…" (a sheet listing them, with "Also delete from all remotes").
- [self] The Menu key or ⇧F10 opens the context menu of the focused row in History, the sidebar and file lists.
- [self] Rows that already have VoiceOver custom actions get the S-094 actions too.
- [unit] A stash's Save as Patch… includes its untracked files (`stash^3`).
Status: todo

## M12 Pull requests

Goal: open, review and merge pull requests (merge requests on GitLab) without leaving Cairn, for GitHub, GitLab, Azure DevOps, Gitea/Forgejo/Codeberg and Bitbucket.
Every story builds on what exists: `GitHostingService` finds the provider from the remote URL, the repository's account (S-114) signs in, with its token in the Keychain, and `PullRequests.provider` gives the pull requests of a repository.
GitHub is built first for every story; S-106–S-109 add the other providers behind the same protocol. Gitea, Forgejo and Codeberg share one adapter. SourceHut (patches by email) and AWS CodeCommit (closed to new customers) are left out.
Words: "Pull Request" everywhere, "Merge Request" on GitLab (`GitHostingProvider.pullRequestNoun`). A PR is shown as "#123" (GitHub, Gitea, Bitbucket, Azure) or "!123" (GitLab).
Network: no PR request runs while the S-071 setting "Check for New Commits" is off unless the user opens a PR page; nothing asks for a password; a missing token means read-only public data or a "Connect Account…" prompt, never an error toast.
Before writing these stories' code, check each provider's current API docs; the shapes named here are from memory and must be confirmed, except in S-095 and S-096.

### S-095 Pull request provider and model
As the developer, I add a hosting provider by writing one adapter that maps its API onto one shared pull request model, so every PR screen works the same on every host.
Swift: `Sources/GitCore/PullRequests/PullRequest.swift` (model), `PullRequestProvider.swift` (protocol, errors, and which repository and account), `PullRequestClient.swift` (HTTP, paging, cache, rate limits), `GitHubPullRequests.swift` (first adapter)
Screens: none (foundation)
Acceptance:
- [unit] `PullRequest` holds number, title, body (Markdown), author (login, name, avatar URL), state (open, draft, merged, closed), source branch and repository (a fork is its own repository, nil when it was deleted), target branch, head SHA, base SHA, created and updated dates, labels, assignees, requested reviewers and teams, review decision (approved, changes requested, review required, not required; nil when the host did not tell), merge state (clean, conflicts, blocked, behind, unknown) and web URL.
- [unit] `PullRequestProvider` covers `list(state:filter:)`, `get`, `forBranch`, `create`, `update` (title, body, draft, reviewers, labels), `close`, `reopen`, `checks(sha)`, `timeline` (comments, reviews, commits pushed, force pushes), `reviewThreads`, `submitReview`, `addComment`, `reply(to:)`, `setResolved`, `mergeOptions`, `merge` and `refspec` (the git ref to fetch, or nil when the host has none). The noun is `GitHostingProvider.pullRequestNoun`.
- [unit] `create` does not set reviewers and labels: `update` does, so that a wrong reviewer does not hide that the pull request was made.
- [unit] The repository comes from the upstream remote of the current branch, else `origin`, else the first remote on a known host. When that is a fork, the pull requests are in the repository of the remote named `upstream`.
- [unit] The API address comes from the web host, with its port: `api.github.com` for github.com, `<host>/api/v3` and `<host>/api/graphql` for GitHub Enterprise.
- [unit] The account is the one of S-114, also for SSH remotes, with the same remembered choice. In the background nobody is asked: several matching accounts, a locked Keychain or a refused token end in `AccountSignInError`. Without an account, or with Git's Saved Credentials, public data is read.
- [unit] A missing or refused account is an `AccountSignInError`, so that `RemoteErrorBanner` offers the fix. Other errors are a `PullRequestError`: `.missingPermission` (403, with the permission when the host names it), `.notFound` (404, also a private repository without access), `.rateLimited(until:)` (403 or 429, also GitHub's secondary limit), `.conflict` (409, e.g. head changed before merge), `.validation(message:)` (400, 405 and 422 with the host's message), `.offline`, `.unconfirmed` (the connection broke after a change was sent, so it may have worked), `.server(status:)`.
- [unit] Pages are counted, never taken from the address in the `Link` header, which could lead the token to another server. Lists stop at 500 items, a timeline at 3000, because its newest entries come last. A redirect is only followed on the same server (a renamed repository).
- [unit] Answers are cached in memory per account and address with ETag / `If-None-Match`; a 304 does not count against GitHub's rate limit.
- [unit] The tests run the adapter against JSON in the shape of the real answers, with invented names and no network.
- [unit] `HostingAccount.tokenPermissions` lists what GitHub needs: Pull requests (Read and write) and Commit statuses (Read) next to Contents, or `repo` for a classic token. The other hosts get theirs with S-106 to S-109.
- [unit] `checks` says when it is not complete: GitHub has no permission for check runs that a fine-grained token could get (checked December 2026), so on private repositories only a classic token sees all of them.
Notes: REST reads work without an account and have a cache; GraphQL gives the review decision, threads, drafts and merge options, and needs an account. "Review Requested" finds requests to me, not to my teams. For the other hosts the shapes are still from memory: `<host>/api/v4` and `X-Next-Page` (GitLab), `dev.azure.com/<org>/<project>/_apis` and `continuationToken` (Azure), `<host>/api/v1` and `Link` (Gitea, Forgejo), `api.bitbucket.org/2.0` and `next` (Bitbucket). `gh` and `glab` are not asked for tokens: Cairn's accounts are the only source. What the app shows is in `PullRequestList` (S-097).
Differences from SourceGit: not in C#.
Status: done

### S-096 Open a pull request in the browser with the branches filled in
As the user, I start a pull request from Cairn on any host with the source and target branches already picked, even with no token.
Swift: `Sources/GitCore/GitHostingService.swift` (`createPullRequestURL`), `Sources/GitCore/PullRequests/PullRequestPage.swift` (target and fork), `Sources/GitCore/PushCommand.swift`, `Sources/CairnMac/RepoModel+ContextActions.swift`, `Sources/CairnMac/PushSheet.swift`, `Sources/CairnMac/RefMenus.swift`, `Sources/CairnMac/UI/ToastOverlay.swift`
Screens: push-new-branch-toast
Acceptance:
- [unit] `createPullRequestURL(for:branch:target:base:)` builds: GitHub `compare/<branch>?expand=1` (GitHub picks the target, see Notes), Gitea and Forgejo `compare/<target>...<branch>?expand=1`, GitLab `-/merge_requests/new?merge_request[source_branch]=<branch>&merge_request[target_branch]=<target>`, Azure `pullrequestcreate?sourceRef=<branch>&targetRef=<target>`, Bitbucket `pull-requests/new?source=<branch>&dest=<target>`, AWS CodeCommit `pull-requests/new/refs/heads/<target>/.../refs/heads/<branch>`, Gitee `pulls/new?source=<branch>`; branch names are percent-encoded (a `/` stays a `/`).
- [unit] The target is the remote's default branch (`refs/remotes/<remote>/HEAD`), else `main`, else `master`, when the remote has it. Otherwise the host picks one.
- [unit] When a remote named `upstream` is another repository on the same host, the pull request goes there. A remote with a push address of its own is a fork of the one it fetches from.
- [self] After a push that creates a new remote branch, a toast offers "Create Pull Request…" (opens the in-app sheet once S-099 is done, the browser before). Not for the default branch.
- [self] "Create Pull Request…" in the branch menus opens the browser. The ⌥ variant "Create Pull Request in Browser" comes with S-099: until then both would do the same.
UX:
- Flow: push a new branch -> toast "Pushed feature/x" with "Create Pull Request…" -> browser opens on the host's create page
- Words: "Create Pull Request…", "Create Merge Request…" (GitLab)
- Access: the toast action is reachable with VoiceOver and stays until dismissed when VoiceOver is on
Notes: checked in December 2026. On GitHub, `compare/<target>...<branch>` of a fork stays inside the fork, while `compare/<branch>` goes to the parent's default branch. GitLab, Gitea and Forgejo are confirmed in their source, Azure's parameter names in Microsoft's docs. Bitbucket's `dest` is only in Atlassian's forum and the CodeCommit address only in dbt's docs. Gitee documents nothing, so its target is left out.
Differences from SourceGit: C# opens the host's page without the target branch and has no push toast action.
Status: done

### S-097 Pull requests in the sidebar
As the user, I see the open pull requests of the repository in the sidebar, with their state, checks and reviews, and I see which of my branches already have one.
Swift: `Sources/GitCore/PullRequests/PullRequestList.swift` (filters, notices, badges, when to ask again), `Sources/CairnMac/RepoModel+PullRequests.swift`, `Sources/CairnMac/SidebarView.swift`, `Sources/CairnMac/SidebarRows.swift` (`PullRequestRow`, `PullRequestMenu`), `Sources/CairnMac/UI/PullRequestBadge.swift`
Screens: branch-sidebar, pr-sidebar-empty, pr-sidebar-no-account, pr-sidebar-rate-limited
Acceptance:
- [snap] A "Pull Requests" section under Remote lists open PRs: state icon (open, draft), title, "#123", the updated time, a checks icon (pending, passing, failing), a review icon (approved, changes requested) and author avatar. Checks and reviews need an account.
- [snap] A filter menu in the section header picks: Open (default), Mine (author is me), Review Requested (me as reviewer), Assigned to Me, Draft, Recently Closed (merged or closed in the last 14 days). The filter is kept per repository, and its icon stays visible while it is not Open.
- [unit] The list refreshes when the repository tab becomes active, after a fetch, pull, push or a deleted remote branch, after another filter or account, and with the "Refresh" item; never on a timer, so not after a background fetch. Two refreshes in 30 seconds reuse the cache; a push in that time waits for the rest of it. After a push Cairn waits 3 seconds, because GitHub updates the pull request a moment later.
- [self] Nothing is asked while Background Fetch is "Do nothing" (S-071), also not by Refresh. The section then says so, with "Open Settings…".
- [unit] A local or remote branch whose upstream is the source of an open PR shows a small "#123" badge on its row, also when the filter hides that PR. A branch with the same name in another fork does not count. A branch without an upstream goes by its name.
- [snap] History rows carry the same badge on the PR's head commit. A double-click on it opens the PR.
- [self] Double-click or Return on a PR row opens its page (S-098).
- [self] The PR row menu: Open, Open in Browser, Copy Link, Copy Number, Copy Source Branch.
- [snap] With no account for the host: "Connect your GitHub account to see pull requests." with "Connect Account…" (opens Settings > Git > Accounts with the host filled in). Public repositories still list PRs without a token.
- [unit] The background never asks which account to use or for the Keychain. The section says what is wrong, and its button ("Choose Account…", "Try Again", "Replace Token…") asks.
- [snap] Rate limited: the section shows "GitHub limit reached, retrying at 14:32" in secondary text, keeps the last list, and asks once more at that time while the repository is on screen.
- [unit] A repository with no hosting provider (local remote, unknown host), or on a host without an adapter (all but GitHub until S-106 to S-109), shows no section at all.
UX:
- Flow: open a repository -> sidebar shows "Pull Requests 4" -> pick a filter -> double-click a PR -> browser
- Surface: sidebar section, like Branches and Tags; collapsed state saved per repository in `RepoUIState`
- States: loading (a spinner in the header, last list kept), empty "No Open Pull Requests", "No Matching Pull Requests" with another filter, no account, missing permission ("This token cannot read pull requests. Add the Pull requests permission."), offline ("Offline, showing the last list"), rate limited, turned off
- Words: "Pull Requests", "Open", "Mine", "Review Requested", "Assigned to Me", "Draft", "Recently Closed", "Refresh", "Connect Account…", "Choose Account…", "Open in Browser", "Copy Link", "Copy Number", "Copy Source Branch"
- Access: a row reads "Pull request 123, Fix login crash, by alice, draft, checks failing, changes requested, updated 2 hours ago"; state is never only a color. The filter is also in the header's own menu
Notes: a fine-grained GitHub token cannot read the check runs of a private repository (S-095), so its rows have no checks icon. Author pictures come from github.com by login; other hosts show initials until S-106.
Differences from SourceGit: not in C#.
Status: done

### S-098 Pull request page: overview, checks and conversation
As the user, I read a pull request in Cairn: its description, status, checks, reviewers and the whole conversation, and I can comment, edit and close it.
Swift: `Sources/GitCore/Markdown.swift`, `Sources/GitCore/PullRequests/PullRequestDetail.swift`, `Sources/CairnMac/PullRequests/` (`PullRequestPageModel`, `PullRequestView`, `PullRequestTimeline`, `EditPullRequestSheet`), `Sources/CairnMac/UI/MarkdownText.swift`, `Sources/CairnMac/RepoModel+PullRequests.swift`
Screens: pr-conversation, pr-conversation-draft, pr-conversation-merged, pr-checks-failing, pr-edit-sheet
Acceptance:
- [self] Double-click or Return on a PR in the sidebar, "Open" in its menu, and a double-click on a badge in History open this page.
- [snap] A PR opens as a page in the repository tab (like History and Local Changes), with a back button to the page it came from; the menu of the back button has the last 5. A comment that is not sent stays while the repository is open.
- [snap] The header shows the state badge (Open, Draft, Merged, Closed), "#123", the title, "alice wants to merge 3 commits into main from feature/login", "Open in Browser" and a "…" menu (Edit Title and Description, Mark as Draft / Ready for Review, Close, Reopen, Copy Link, Refresh). Merge… (S-103), Review… (S-101) and Check Out (S-104) come with their stories.
- [snap] The page has the conversation only: the tabs Commits and Files come with S-100. It shows the description rendered as Markdown (headings, lists, tables, code blocks with the existing `SyntaxHighlighter`, links, task lists read-only), then the timeline in order: comments, reviews with their state, review comments by line with a few lines of diff around them, commits pushed, force pushes, label, assignee, title and reviewer changes, merges and closes.
- [unit] Pictures load only from the host's own servers and without the token; any other picture is a link, because its server would learn who reads the text. Pictures of private repositories are links too.
- [snap] A side column lists Reviewers with each one's state, Assignees, Labels and Linked Issues (the ones the merge closes). References of the repository's issue tracker rules (S-044) are links in the texts.
- [snap] Checks: a summary row "2 failing, 1 pending, 12 passing", expanded to one row per check with its name, state, duration and "Details" (opens the host's log page); open by itself while one fails. GitHub check runs and commit statuses map to the same row; the other hosts follow in S-106–S-109.
- [self] A comment box at the end of the timeline posts a comment (⌘Return), with Markdown preview (a Write / Preview toggle). A comment that fails stays in the box.
- [unit] Edit Title and Description sends only what the user changed; when someone else changed the same field, it shows their version and asks which to keep.
- [unit] The page refreshes when it becomes visible, when Cairn becomes the active app and after each action, but reuses an answer of the last 30 seconds; a new comment from someone else arrives on the next refresh, with a "2 New" pill that scrolls to it.
- [unit] Mentions (`@login`) and issue references (`#45`, `owner/name#45`) are links to the host's pages; SHAs are links that select the commit in History when a branch or tag has it, else they open the host's page.
UX:
- Flow: sidebar PR row -> Conversation -> read -> comment ⌘Return -> or Review… / Merge…
- Surface: a page inside the repository window, not a sheet, because people read it, switch to the diff and come back
- States: loading (the header from the list, then "Loading Pull Request…"), not found ("Pull request #123 was not found, or this account can’t see it."), offline (the last answer stays), merged (merge commit SHA linked; "Delete Branch" comes with S-103), closed (Reopen), draft ("Ready for Review"), no account (read-only, "Connect your GitHub account to write a comment.")
- Words: "Open in Browser", "Edit Title and Description…", "Mark as Draft", "Ready for Review", "Close Pull Request", "Reopen", "Comment", "Write", "Preview", "Details", "2 New", "Use Theirs", "Keep Mine"
- Access: the timeline is a list of items each read as "alice commented 2 hours ago: …"; checks are read with their state word
Differences from SourceGit: not in C#.
Status: done

### S-099 Create a pull request in the app
As the user, I open a pull request from a branch without leaving Cairn, with a title and description made from my commits.
Swift: `Sources/CairnMac/PullRequests/CreatePullRequestSheet.swift`, `Sources/GitCore/PullRequests/PullRequestDraft.swift` (title, body from commits, templates), `Sources/CairnMac/RefMenus.swift`, `Sources/CairnMac/RepoModel+ContextActions.swift`
Screens: pr-create-sheet, pr-create-not-pushed, pr-create-no-account, pr-create-reviewers-popover
Acceptance:
- [unit] The title is the subject of the only commit, or the branch name made readable (`feature/login-crash` -> "Login crash") when there are several; the body is the commit body for one commit, or a list of the subjects for several.
- [unit] A PR template in the repository is used as the body when present: `.github/pull_request_template.md`, `.github/PULL_REQUEST_TEMPLATE/*.md` (a menu to pick one), `.gitlab/merge_request_templates/*.md`, `.azuredevops/pull_request_template.md`, `.gitea/pull_request_template.md`; the commit list is added under it.
- [snap] The sheet shows: Source (branch, read-only, with its remote), Target (branches of the target repository, default branch first), Title, Description (Write / Preview), Draft toggle, Reviewers, Assignees and Labels (lists with a search field, of the first 500; hidden when the account may not set them), and a summary "3 commits, 12 files changed, +240 −31" from the local merge base.
- [self] A branch that is not pushed, or is ahead of its upstream, shows "This branch has 2 commits that are not on origin" with "Push and Create" (pushes with the S-009 command, then creates).
- [unit] A PR that already exists for this source and target is found before creating; the sheet then says "Pull request #123 already exists" with "Open".
- [self] Create sends the request, closes the sheet, opens the new PR page (S-098) and shows a toast "Created pull request #124" with "Copy Link".
- [unit] A 422 from the host (no commits between branches, branch not on the remote) shows the host's message in the sheet; the draft text is kept.
- [unit] The draft (title, body, target) is kept per branch in `RepoUIState` until the PR is created, so closing the sheet by mistake loses nothing.
UX:
- Flow: branch menu "Create Pull Request…" / push toast / ⌘K -> sheet prefilled -> edit -> Create (⌘Return) -> PR page
- Surface: sheet (one task with a clear end)
- States: not pushed, already exists, no commits between branches ("main already contains every commit of feature/x"), no account (sheet replaced by "Connect Account…" and "Create in Browser"), sending (Create shows a spinner, fields disabled)
- Words: "Create Pull Request", "Source", "Target", "Title", "Description", "Create as Draft", "Reviewers", "Assignees", "Labels", "Push and Create", "Create", "Create in Browser", "Cancel"
- Access: every field has a label; the reviewer picker is a searchable list usable with arrows and Return
Differences from SourceGit: C# opens the browser.
Notes: the text and target are kept, the chosen people, labels and Draft are not. The target list and the summary are from the last fetch. A local branch that tracks its target under another name, as git makes it from `origin/main`, counts as not pushed. A diverged branch has "Push…" instead of a force push. The ⌥ variant "Create Pull Request in Browser" is in the branch menus.
Status: done

### S-100 See a pull request's commits and files
As the reviewer, I see the commits and the full diff of a pull request in Cairn's own diff viewer, the same as for a local commit.
Swift: `Sources/GitCore/PullRequests/PullRequestChanges.swift` (fetch, compare, viewed files), `Sources/CairnMac/PullRequests/PullRequestChangesViews.swift`, `Sources/CairnMac/PullRequests/PullRequestPageModel.swift`, `Sources/CairnMac/UI/ChangedFilesPane.swift`
Screens: pr-files, pr-files-outdated, pr-commits
Acceptance:
- [snap] The pull request page (S-098) gets the tabs Conversation, Commits and Files, with ⌥⌘1/⌥⌘2/⌥⌘3 as in a commit: ⌘1–⌘4 are History, Local Changes, Stashes and Statistics.
- [unit] The PR head is fetched into a hidden ref without touching branches: `git fetch <remote> +<refspec>:refs/cairn/pr/<number>/head`, and the target to `…/base` (its branch, or for a merged or closed one the commit the host names), with `refs/pull/<n>/head` (GitHub, Gitea), `refs/merge-requests/<n>/head` (GitLab), `refs/pull/<n>/merge` then its second parent (Azure). Bitbucket has no PR ref: the source branch is fetched from the source repository URL (a fork too). Commands go through `Git.run` and appear in the Command Log.
- [unit] The diff is `merge-base(base, head)..head` (three-dot, as the hosts show it), computed with the existing `CompareRevisions` and `TextDiff`; the merge base comes from git, not from the API.
- [unit] When the API's head SHA differs from the fetched one, Cairn fetches again; if it still differs the page says "The pull request changed, showing abc1234" and offers Refresh.
- [snap] The Files tab is the existing file list + diff layout (tree or list, filter, side by side or unified, context lines S-078, image and LFS diff) with a header "12 files changed, +240 −31" and per-file "Viewed" checkboxes.
- [unit] "Viewed" is stored per PR, file and blob SHA in `RepoUIState`; a file that changes after being viewed is unchecked and marked "Changed since viewed". On GitHub it is also sent with the `markFileAsViewed` GraphQL mutation when the token allows it.
- [snap] A commit picker at the top shows "All Changes", each commit, and "Changes Since Last Review" (from your last review's commit SHA); picking one diffs that range.
- [snap] The Commits tab lists the PR's commits like History rows (avatar, subject, SHA, date, signature state); selecting one shows its message, files and diff below.
- [self] Files over the S-003 size limit and binary files use the existing placeholders; generated files the host marks (`linguist-generated`) are collapsed with "Generated file, show diff".
UX:
- Flow: PR page -> Files (⌥⌘3) -> pick a file -> read the diff -> mark Viewed (V) -> next file (the existing changed-file navigation)
- Surface: the existing diff layout inside the PR page; no new viewer
- States: fetching ("Getting the changes from origin…" with Cancel), fetch failed (git's message and Retry), changed since viewed. The files come from git, so there is no limit and no paging
- Words: "Files", "Commits", "All Changes", "Changes Since Last Review", "Viewed", "Changed" (tooltip "Changed since viewed"), "Refresh", "Generated file, show diff"
- Access: the Viewed checkbox is in the row's VoiceOver label and is toggled with V; the commit picker is a menu
Differences from SourceGit: not in C#.
Notes: "Viewed" goes to GitHub but is not read from it. The refs under `refs/cairn/pr/` are never deleted. A commit has no "Viewed" checkboxes, because it is not the whole change of a file. Checked against real pull requests in December 2026: the file and commit counts are those of GitHub.
Status: done

### S-101 Review a pull request
As the reviewer, I approve a pull request, request changes or just comment, with a summary, in one review.
Swift: `Sources/CairnMac/PullRequests/PullRequestReviewPopover.swift`, `Sources/GitCore/PullRequests/PullRequestReview.swift`, `Sources/CairnMac/PullRequests/PullRequestPageModel.swift`
Screens: pr-review-popover, pr-review-own-popover
Acceptance:
- [snap] "Review…" opens a popover with a summary text box (Write / Preview) and three choices: Comment, Approve, Request Changes, plus the number of pending line comments (S-102) that will be sent with it.
- [unit] Each choice maps to the host: GitHub and Gitea review events `COMMENT`, `APPROVE`, `REQUEST_CHANGES`; GitLab approve (`/approve`) or a note, and "Request Changes" only where the host supports it (GitLab 17.x+ reviewer state), else hidden; Azure DevOps vote 10 (Approve), 5 (Approve with Suggestions, an extra choice on Azure only), −5 (Wait for Author), −10 (Reject); Bitbucket approve or request changes.
- [unit] Your own PR offers Comment only on hosts that do not let authors approve, and says why.
- [unit] An approval can be taken back where the host allows it ("Remove Approval": GitLab unapprove, Azure vote 0, Bitbucket unapprove, GitHub dismiss own review is not allowed and is not shown).
- [self] After submitting, the header's review state and the timeline update and a toast says "Approved #123" / "Requested changes on #123" / "Commented on #123".
- [unit] If the PR head moved since the diff was loaded, the review still goes to the commit that was shown (`commit_id` on GitHub), and the popover warns "New commits were pushed since you loaded the diff" with "Review New Changes".
UX:
- Flow: PR page -> Review… (⇧⌘R) -> write summary -> pick Approve -> Submit Review (⌘Return)
- Surface: popover anchored on the Review button (short, one decision, stays next to what it is about)
- States: pending comments count, own PR, head moved, sending, failed (host's message, summary kept)
- Words: "Review…", "Comment", "Approve", "Approve with Suggestions" (Azure), "Request Changes", "Wait for Author" (Azure), "Reject" (Azure), "Submit Review", "Remove Approval", "1 pending comment will be sent"
- Access: the choices are a radio group; the popover traps focus and Escape closes it without losing the text
Differences from SourceGit: not in C#.
Notes: done for GitHub. The number of pending line comments comes with S-102, the verdicts of the other hosts and "Remove Approval" with S-106 to S-109. GitHub needs a summary for Comment and Request Changes. The summary is kept until the repository is closed. Closed and merged pull requests have no Review….
Status: done

### S-102 Comment on lines in a pull request diff
As the reviewer, I comment on a line or a range of lines in the diff, reply to and resolve threads, and suggest a change, then send my comments together with the review.
Swift: `Sources/CairnMac/DiffView.swift` (comment gutter), `Sources/CairnMac/DiffBodies.swift`, `Sources/CairnMac/DiffLineComments.swift`, `Sources/CairnMac/PullRequests/PullRequestLineComments.swift`, `Sources/GitCore/PullRequests/PendingComment.swift` (diff line -> host position, pending comments)
Screens: pr-files-thread, pr-files-new-comment, pr-files-suggestion, pr-files-outdated-thread
Acceptance:
- [unit] `DiffAnchor` turns a diff line into the host's position: GitHub `path` + `line` + `side` (+ `start_line`/`start_side` for a range); GitLab `position` with `base_sha`, `start_sha`, `head_sha`, `old_path`, `new_path`, `old_line`/`new_line` (and `line_range`); Azure `threadContext` with `filePath` and `rightFileStart`/`leftFileStart` line and offset; Gitea `path` + `new_position`/`old_position`; Bitbucket `inline.path` + `to`/`from`. Tested with fixtures for added, removed, context and renamed-file lines.
- [unit] It works in unified and side-by-side views and at every context size (S-078), because anchors use file line numbers, not diff row indexes.
- [snap] Hovering a line shows a "+" in the gutter; clicking it (or ⌥Return on the focused line) opens a comment box under the line; dragging over several gutter rows or shift-clicking comments on a range.
- [snap] Existing threads show under their line: comments with author and time, a reply box, "Resolve" / "Unresolve", and a collapsed state for resolved threads ("Resolved by bob, show").
- [unit] Threads on lines that no longer exist in the shown diff are "Outdated": listed at the top of the file with the code they were made on (from the host), and never placed on a wrong line.
- [self] "Add Single Comment" posts at once; "Start a Review" / "Add to Review" keeps the comment pending, shown with a "Pending" label, editable and deletable, until the review is sent (S-101). Pending comments are kept in `RepoUIState` across restarts and stored on the host as a pending review where it supports one (GitHub, Gitea).
- [self] "Suggest Change" puts the selected lines into a ```` ```suggestion ```` block (GitHub, GitLab, Gitea); the PR author sees "Apply Suggestion" which commits it through the host's API (GitHub) or, on other hosts, applies it to the local checkout as an unstaged change.
- [snap] The file list shows a comment count per file; the Files tab header has "Next Comment" / "Previous Comment" next to the hunk navigation.
UX:
- Flow: Files -> hover a line -> + -> type -> Start a Review -> more comments -> Review… -> Approve -> Submit Review
- Surface: inline in the diff (the comment belongs to the line)
- States: pending, posted, resolved (collapsed), outdated, sending, failed (text kept, Retry)
- Words: "Add Single Comment", "Start a Review", "Add to Review", "Pending", "Reply", "Resolve Conversation", "Unresolve", "Outdated", "Suggest Change", "Apply Suggestion", "Next Comment", "Previous Comment"
- Access: ⌥Return on the focused diff line opens the comment box; threads are announced as "2 comments on line 42"; the "+" is not the only way in, the line's context menu has "Comment on Line…"
Differences from SourceGit: not in C#.
Notes: done for GitHub; the positions of the other hosts come with S-106 to S-109. Not built: "Apply Suggestion", because GitHub's API has no call for it (it needs the checked out branch, S-104). Pending comments are kept in Cairn only, not as a pending review on GitHub. A comment is possible up to three lines from a change, which is what GitHub takes, and not on a single commit. A diff has no focused line, so ⌥Return comments on the first line of the change last jumped to.
Status: done

### S-103 Merge a pull request
As the maintainer, I merge a pull request from Cairn with the method the repository allows, and see clearly what blocks it when it cannot be merged.
Swift: `Sources/CairnMac/PullRequests/MergePullRequestSheet.swift`, `Sources/GitCore/PullRequests/PullRequestMerge.swift`, `Sources/CairnMac/RepoModel+PullRequests.swift`
Screens: pr-merge-sheet, pr-merge-blocked, pr-merge-conflicts, pr-merge-auto
Acceptance:
- [unit] `mergeOptions` reads which methods the repository allows: GitHub `allow_merge_commit` / `allow_squash_merge` / `allow_rebase_merge`; GitLab project `merge_method` (merge, rebase_merge, ff) and `squash_option`; Azure merge strategy policies (noFastForward, squash, rebase, rebaseMerge); Gitea repository settings; Bitbucket `merge_strategies` of the branch model. Methods the host forbids are not offered.
- [snap] The sheet shows the method (Create a Merge Commit, Squash and Merge, Rebase and Merge, Fast-Forward on GitLab, Semi-Linear on Azure), the commit title and message (prefilled as the host would: squash lists the commits, merge uses "Merge pull request #123 from …"), "Delete source branch after merge" (checked when the host's default says so), and the last method used per repository from `RepoUIState`.
- [snap] Blockers are listed with what to do, from the API: failing or pending required checks, missing required approvals ("Needs 1 more approval"), changes requested, conflicts with the target, branch behind the target when the target requires it to be up to date ("Update Branch" calls the host's update API), draft, unresolved threads when required, and a branch protection rule the user is not allowed to bypass.
- [self] With pending checks, "Merge When Checks Pass" turns on auto-merge (GitHub `enablePullRequestAutoMerge`, GitLab `merge_when_pipeline_succeeds`, Azure auto-complete, Gitea `merge_when_checks_succeed`); the header then shows "Will merge when checks pass" with "Cancel Auto-Merge".
- [unit] An administrator bypass (GitHub `admin` merge) is a separate checkbox "Merge without waiting for requirements", shown only when the API says the user can, and asks for confirmation.
- [unit] The merge sends the head SHA that was shown (`sha` on GitHub, `sha` on GitLab, `lastMergeSourceCommit` on Azure); a 409 because the head moved shows "New commits were pushed, review them first" and reloads the PR.
- [self] After the merge: toast "Merged #123 into main" with "Pull main"; the PR page shows Merged; when the source branch was deleted on the host and the local branch has no other commits, the toast also offers "Delete Local Branch".
- [unit] After a merge Cairn runs a quick fetch of the target remote (S-007 quick-fetch) so History shows the merge.
UX:
- Flow: PR page -> Merge… -> pick method -> edit message -> Merge (⌘Return) -> toast -> Pull main
- Surface: sheet (a consequential action with options and a message to edit); blockers are shown in the sheet and on the header's Merge button tooltip
- States: ready, blocked (Merge disabled with the reasons above), conflicts ("This branch has conflicts with main" with "Check Out and Resolve" that checks out the PR (S-104), merges the target in and opens the conflict editor S-073), auto-merge on, merging (spinner, Cancel disabled), failed (host's message)
- Words: "Merge…", "Create a Merge Commit", "Squash and Merge", "Rebase and Merge", "Fast-Forward", "Delete source branch after merge", "Merge When Checks Pass", "Cancel Auto-Merge", "Update Branch", "Check Out and Resolve", "Merge", "Merged #123 into main", "Pull main", "Delete Local Branch"; confirmation for bypass "Merge without required checks and reviews?" with "Merge Anyway" and "Cancel"
- Access: each blocker is a text row with an icon, never only a red color; the method is a radio group
Differences from SourceGit: not in C#.
Notes: done for GitHub; the other hosts come with S-106 to S-109. "Check Out and Resolve" is not offered for a fork that does not allow edits. A target with a merge queue is merged in the browser. GitHub does not delete the branch after an auto-merge unless the repository always does.
Status: done

### S-104 Check out a pull request locally
As the reviewer, I check out a pull request's branch, including one from a fork, to build and test it, and push fixes back when the author allows it.
Swift: `Sources/GitCore/PullRequests/PullRequestCheckout.swift`, `Sources/CairnMac/PullRequests/CheckoutPullRequestSheet.swift`
Screens: pr-checkout-sheet, pr-checkout-worktree
Acceptance:
- [unit] For a PR from the same repository, Check Out creates or updates a local branch with the source branch name, tracking `<remote>/<branch>`, with the existing S-013 checkout (stash-and-reapply and S-070 overwrite rules apply).
- [unit] For a PR from a fork, the local branch is `pr/<number>-<source branch>`; its upstream is the fork's branch on a remote named after the fork owner, added only when "Allow edits by maintainers" (GitHub `maintainer_can_modify`, GitLab `allow_collaboration`) is on, else it is fetched from the PR ref with no upstream and pushing is disabled with "The author does not allow edits".
- [self] The sheet offers "Check Out" and "Check Out as Worktree…" (S-046) and remembers the choice per repository.
- [unit] A local branch that has commits not in the PR is not overwritten without the S-070 warning.
- [self] The PR row in the sidebar (S-097) gets "Check Out" in its menu.
- [self] The branch row then shows the PR badge (S-097) and its menu has "Open Pull Request #123".
UX:
- Flow: PR row or page -> Check Out -> sheet (only when choices matter: fork, worktree, local changes) -> branch checked out -> toast "Checked out #123 as feature/login"
- Surface: no sheet for the plain case; sheet when there are choices
- Words: "Check Out", "Check Out as Worktree…", "Open Pull Request #123", "The author does not allow edits"
- Access: same as S-013
Differences from SourceGit: not in C#.
Notes: done for GitHub; the other hosts come with S-106 to S-109. A diverged local branch is checked out as it is unless the user turns "Overwrite existing branch" on. A merged or closed one is a copy without a remote. The Push sheet refuses a copy of a fork while its pull request is open. "Check Out and Resolve" goes to Local Changes, where each file opens the conflict editor.
Status: done

### S-105 Pull request notifications and quick access
As the user, I know when a pull request needs me (a review request, a new comment on mine, failing checks) without opening the host's site.
Swift: `Sources/CairnMac/RepoModel+PullRequests.swift`, `Sources/CairnMac/ContentView.swift` (toolbar), `Sources/GitCore/CommandPalette.swift`, `Sources/CairnMac/AppSettings.swift`
Screens: toolbar-pr-dot, palette-pr
Acceptance:
- [unit] On each sidebar refresh (S-097), PRs that changed since the last one seen are compared: a review requested from me, a new review or comment on a PR I wrote, checks that turned failing on a PR I wrote, a PR of mine that was merged or closed.
- [snap] Those show as a dot on the Pull Requests section header and on the PR rows ("Needs your review", "New comments", "Checks failing").
- [self] An optional macOS notification (Settings > Git > Pull Requests, off by default) is sent for the same events while Cairn is open; clicking it opens the PR page in its repository tab.
- [self] ⌘K lists open PRs as "#123 Fix login crash" and actions "Create Pull Request", "Open Pull Request for Current Branch", "Review Requested".
UX:
- Words: "Needs your review", "New comments", "Checks failing", "Merged", "Notify me about pull requests"
- Access: the dot has a VoiceOver label "3 pull requests need attention"
Differences from SourceGit: not in C#.
Status: todo

### S-106 GitLab merge requests
As a GitLab user (gitlab.com or self-hosted), I get every M12 feature for merge requests.
Swift: `Sources/GitCore/PullRequests/GitLabPullRequests.swift`, fixtures under `Tests/GitCoreTests/Fixtures/PullRequests/gitlab/`
Screens: the M12 screens with a GitLab fixture repository
Acceptance:
- [unit] The adapter maps `/projects/:id/merge_requests` (`iid` is the number), notes and discussions (threads, `resolvable`, `resolved`), approvals (`/approvals`, `/approve`, `/unapprove`), pipelines and jobs (checks), `merge` with `squash`, `should_remove_source_branch`, `merge_when_pipeline_succeeds` and `sha`, and `/rebase` for "Update Branch".
- [unit] The project id is the URL-encoded path (`group%2Fsubgroup%2Frepo`), so nested groups work.
- [unit] Draft is the `draft` field; marking draft or ready edits the title prefix only on GitLab versions that need it.
- [unit] Diff positions use the MR's `diff_refs` (base, start, head SHAs); a comment on a line that GitLab cannot place returns 400 and is shown as "GitLab could not place this comment on the line" with the text kept.
- [unit] Self-hosted GitLab is detected from a `HostingAccount` with provider GitLab and any host, and from `/api/v4/version` when the host is unknown and a token is set.
- [snap] The sidebar section (S-097) shows for GitLab, with the authors' own pictures.
- [snap] Words say "Merge Request" and "!123" everywhere.
Differences from SourceGit: not in C#.
Status: todo

### S-107 Azure DevOps pull requests
As an Azure DevOps user, I get every M12 feature for Azure Repos pull requests.
Swift: `Sources/GitCore/PullRequests/AzureDevOpsPullRequests.swift`, tests with their answers in `Tests/GitCoreTests/AzureDevOpsPullRequestsTests.swift`
Acceptance:
- [unit] The adapter uses `_apis/git/repositories/{repo}/pullrequests` (api-version 7.1): reviewers with votes, threads (`threadContext` for line comments, `status` active/fixed/closed for resolve), iterations (to know which commits a review saw), policy evaluations (required reviewers, build, comment resolution, linked work items) as blockers and checks, `completionOptions` for merge strategy and delete source branch, and `autoCompleteSetBy` for auto-merge.
- [unit] Work items linked to the PR show as Linked Issues; "Link Work Item…" adds one by id.
- [unit] Organization and project come from `GitHostingContext`; old `<org>.visualstudio.com` URLs work too.
- [unit] The token is a PAT sent as Basic auth with an empty user name.
- [snap] `pr-azure-conversation` and `pr-azure-merge-sheet`, light and dark.
- [manual] Against a real Azure DevOps repository: list, review with a comment on a line, link a work item, merge, check out and create. Not tried yet.
Differences from SourceGit: not in C#.
Notes: the shapes come from Microsoft's documentation (7.1), recorded answers and open source clients. The names of system threads are not documented. Azure DevOps has no "Update Branch", no assignees and no date of the last change; viewed files are remembered only in Cairn. A description has at most 4000 characters. "Request Changes" sends the vote "Waiting for the author", never "Rejected". The sidebar asks for the checks of the 20 newest pull requests only, and reviewers come from the first 20 teams of the project.
Status: done, except the manual check

### S-108 Gitea, Forgejo and Codeberg pull requests
As a Gitea, Forgejo or Codeberg user, I get every M12 feature.
Swift: `Sources/GitCore/PullRequests/GiteaPullRequests.swift`, fixtures under `Tests/GitCoreTests/Fixtures/PullRequests/gitea/`
Acceptance:
- [unit] One adapter serves Gitea, Forgejo and Codeberg (`/api/v1/repos/{owner}/{repo}/pulls`, reviews, review comments, commit statuses, `merge` with `Do` = merge, rebase, rebase-merge, squash, fast-forward-only and `delete_branch_after_merge`).
- [unit] Features the server's version lacks (from `/api/v1/version`) are hidden, not shown as errors.
Differences from SourceGit: not in C#.
Status: todo

### S-109 Bitbucket Cloud pull requests
As a Bitbucket Cloud user, I get every M12 feature.
Swift: `Sources/GitCore/PullRequests/BitbucketPullRequests.swift`, fixtures under `Tests/GitCoreTests/Fixtures/PullRequests/bitbucket/`
Acceptance:
- [unit] The adapter uses `/2.0/repositories/{workspace}/{repo}/pullrequests`: participants (approved, changes requested), comments with `inline` positions and `resolve`, commit statuses as checks, `merge` with `merge_strategy` and `close_source_branch`.
- [unit] Bitbucket has no PR ref: S-100 and S-104 fetch the source branch from the source repository's clone URL.
- [unit] Auth uses an app password or API token with the user name from `HostingAccount.username`.
- [unit] Bitbucket Server / Data Center is not covered and shows "Bitbucket Server is not supported yet" instead of the section.
Differences from SourceGit: not in C#.
Status: todo

## M13 Statistics

### S-110 Statistics page
As the user, I see who works on a repository, when, and on which files, in a page I can find from the sidebar, the menu and ⌘K.
Ref: `src/Views/Statistics.axaml`, `src/Commands/Statistics.cs` (the commit chart and author list)
Swift: `Sources/GitCore/StatisticsDetail.swift` (`StatisticsLog`, `StatisticsDetail`), `Sources/GitCore/StatisticsCommand.swift` (`build`), `Sources/CairnMac/StatisticsView.swift`, `Sources/CairnMac/StatisticsParts.swift`
Screens: statistics, statistics-author
Acceptance:
- [unit] Commits, authors and dates load first; a second `git log --numstat --no-renames` adds the changed files without blocking the page (`StatisticsLog`).
- [unit] For a period, a branch and an optional author: commits, authors, active days, lines added and removed, commits by weekday and hour, and the top files, folders and file types by commits (a folder or type counts once per commit) (`StatisticsDetail`).
- [unit] The activity heatmap covers the 53 weeks ending this week and follows the author, not the period.
- [snap] The page shows summary tiles, the commit chart, the activity heatmap, authors with their share, Share of Commits or the chosen author's numbers, Commit Times and Hotspots.
- [snap] Choosing an author filters every card, and the chip in the header clears it.
UX:
- Flow: Workspace › Statistics, View › Statistics (⌘4), Repository › Statistics, or ⌘K "Statistics" -> pick a period and a branch -> click an author to see only their commits -> × on the chip or click the author again to go back
- Surface: sidebar page (a place people come back to), not a sheet
- States: loading "Loading statistics…"; no commits "No Commits Yet"; error "Unable to Load Statistics" with git's message; file pass running "Counting changed files…" and "…" in Lines Changed; empty period "No commits in this period"
- Words: "Statistics", "All Branches", "Commits", "Activity", "Authors", "Share of Commits", "Commit Times", "Hotspots", "Files", "Folders", "File Types", "Lines Changed", "Active Days"; tooltips on every heatmap cell ("3 commits on 18 Dec 2026")
- Access: each heatmap is one VoiceOver element with a summary value; authors are buttons with name, commits and share, and say they are selected; line counts read "N lines added, M removed", never only green and red
Differences from SourceGit: C# has a dialog with the commit chart and author list; the page, heatmaps, author detail and hotspots are not in C#.
Status: done

## M14 Accounts
Goal: an account added once in Settings signs in to fetch, pull, push and clone, and sets who commits. Work and personal accounts on one host never mix.
Builds on Settings > Git > Hosting Accounts (`HostingAccount`, tokens in the Keychain), which today only loads avatars. Pull requests stay in M12 and use the matching from S-114.
Order: S-121, S-123, S-114, S-115 first; they are useful on their own. Then S-122, S-117, S-118 to S-120. S-116 waits for the client ID of a GitHub App.
Rules for every story:
- A token is never in command arguments, the command log, `accounts.json`, git config, or the environment that hooks see. A program that runs as the user, such as a hook, can still ask Cairn's credential helper for it, as it can with git's own Keychain helper. Few permissions on the token are the protection.
- A token is only sent over HTTPS, to the host it was saved for.
- Tests use their own token storage, never the user's Keychain.
- SSH remotes keep using SSH keys. The account still counts for commit identity, clone lists and pull requests.
- Everything here works only inside Cairn. Git in the terminal, other apps and custom actions are unchanged.
Words: "Account", "Access Token", "Automatic", "Git's Saved Credentials" (no account; git's own credential helper signs in).

### S-121 Keep accounts and tokens safe
As the user, I never lose my accounts, and an edited account never sends my token to another server.
Swift: `Sources/GitCore/HostingAccount.swift`, `Sources/CairnMac/HostingAccountsModel.swift`, `Sources/CairnMac/AccountsSettings.swift`
Screens: account-sheet
Acceptance:
- [unit] `accounts.json` holds no secret: service, host, organization, user name, and later the commit identity. Only the user can read and write it (0600), also after every save.
- [unit] An `accounts.json` that cannot be read is kept and never overwritten. Settings says so and offers "Show in Finder".
- [unit] New fields are optional, and an unknown service is kept, so stable and nightly builds can share the file.
- [unit] The host is saved in the Keychain with the token. A token is only used for that host, whatever `accounts.json` says.
- [self] Changing the service or host of an account asks for the token again. Test Connection never sends the saved token to a host that was just typed.
- [unit] All tokens are in one Keychain item, so an update asks once and not once per account. Tokens saved by earlier versions move there; the old items are deleted only after the new one was read back.
- [unit] Two Cairn processes that save at once do not lose a token (file lock, then read again before writing).
- [unit] Background work reads the Keychain without a dialog and fails quietly. Only something the user started may show one.
- [self] After an update, Settings > Git explains the macOS dialog before it appears: "macOS asks because Cairn was updated. Choose Always Allow.", with "Allow Access…". The same explanation before a fetch, pull or push comes with S-115.
- [unit] Deny keeps the account and its token and says "Cairn can't read the access token."; "Allow Access…" stays to try again.
- [manual] Update from one ad hoc signed build to the next: one dialog, and none after Always Allow, also for the credential helper.
Notes: releases are signed ad hoc, without a paid Developer ID, so macOS sees each update as another app. Tested 2026-12-23: a second ad hoc build, and one with the same self-signed certificate, both fail to read the login Keychain without a dialog (-25293).
UX:
- Flow: update Cairn -> Settings > Git -> Allow Access… -> macOS dialog -> Always Allow
- Surface: a banner in Settings > Git, also for a file that cannot be read
Status: doing (left: the [manual] check of an update)

### S-123 Know which permissions a token needs
As the user, I see which permissions to enable when I create a token, and Test Connection tells me if it can read my code.
Swift: `Sources/GitCore/HostingAccount.swift`, `Sources/CairnMac/AccountsSettings.swift`, `Sources/CairnMac/HostingAccountsModel.swift`
Screens: account-sheet
Acceptance:
- [unit] `HostingAccount.tokenHelp` for Azure DevOps lists Code (Read & Write), Graph (Read) and Identity (Read), and for pull requests Build (Read) and Work Items (Read & Write).
- [unit] The help for every other host names the permissions for fetch and push.
- [self] "Create Token…" opens the token page of the host in the browser; it is hidden for hosts without a known page.
- [unit] Test Connection on Azure DevOps checks Code and Graph separately and names the one that is missing. An Azure token without Graph can still be saved.
- Test Connection does not claim that push works: only a push can prove write access.
- [manual] A real Azure DevOps token with only the listed permissions passes.
- [snap] `account-sheet` for Azure DevOps and GitHub, light and dark.
UX:
- Flow: Settings > Git > Add Account… -> choose service -> Create Token… -> paste -> Test Connection -> Add Account
- Surface: the existing account sheet
- States: testing; connected; "This token can't read code. Enable Code (Read & Write)."; expired or wrong token; no network
Status: done

### S-114 The right account for each repository
As the user with several accounts on one host, I get the right account for each repository, and can choose another one.
Swift: `Sources/GitCore/AccountSignIn.swift`, `Sources/CairnMac/RepositorySettingsView.swift`, `Sources/CairnMac/AccountPrompts.swift`
Screens: repository-settings
Acceptance:
- [unit] Order: the account chosen for the repository; then one whose owner (organization, group or user) matches the remote; then the only account for that host, if it has no owner set.
- [self] When several accounts are left, Cairn does not guess, and does not fall back to Git's Saved Credentials, which could be the wrong person too. Fetch, Pull, Push or Clone asks "Which account should Cairn use for <repository>?", goes on with the answer and remembers it. Cancel stops the command.
- [unit] Until the user chose, background checks skip the repository, avatars load without an account, and commits use git's own identity.
- [unit] Matching uses the address git really uses, after `insteadOf`; a push uses the push URL, which can differ from the fetch URL.
- [unit] Worktrees share the choice of their repository. A choice for a host that no remote uses any more is ignored.
- [unit] Host and port must both match; `dev.azure.com` still covers `<org>.visualstudio.com`.
- [unit] Two remotes on different hosts each get their own account. The chosen account only applies to remotes on its host.
- [self] Repository settings has an Account menu: Automatic (with the account it found), each account for the hosts of the remotes, and Git's Saved Credentials. The choice survives a restart.
- [unit] Deleting an account sets repositories that chose it back to Automatic.
- [unit] Existing accounts load unchanged; avatars use the same matching.
- [snap] `repository-settings` with Automatic, a chosen account, and several matches, light and dark.
UX:
- Flow: Repository settings -> Account -> choose. Applies at once
- Surface: one menu row in the existing page (one value)
- States: no account for this host shows "Add Account…"; several matches "Several accounts match. Choose one."; the question before a command is a sheet, as the command waits for it
Notes: the choice is kept in the repository's `.git/config` as `cairn.<host>.account`, one per host, so worktrees share it. The question before a command is an alert over the open sheet.
Status: done

### S-115 Fetch, pull and push with an account
As the user, I fetch, pull and push over HTTPS with my account, without typing a password.
Swift: `Sources/GitCore/AccountSignIn.swift`, `Sources/CairnMac/AccountPrompts.swift`, `Sources/CairnMac/CairnMacApp.swift`
Depends: S-114
Acceptance:
- [unit] For a remote with a matching account, git asks Cairn for the login through a credential helper limited to that host. The helper gets the account's id, never the token, and reads the Keychain itself. It checks HTTPS, host and port again before it answers.
- [unit] The helper ignores git's `store` and `erase`, so a failed push never deletes a token. With no token it answers `quit=1`, so no password dialog follows.
- [unit] `GIT_CONFIG_COUNT` settings the user already has in the environment are kept.
- [unit] Git's other helpers are off for that host in that command, so they neither win nor save a copy of the token. With no matching account the command is the same as today.
- [unit] It covers fetch, pull, push, `ls-remote` checks, deleting remote branches and tags, clone, submodules (each with the account of its owner; without one, git signs in for it), and Git LFS.
- [unit] It works with an empty Username, and with a user name in the remote URL (`https://org@dev.azure.com/…`).
- [unit] An `http://` remote never gets the token.
- [self] After an update, a fetch, pull or push the user starts explains the macOS dialog first (S-121), then goes on. Deny stops the command with "Try Again".
- [unit] No token appears in the command log or in the environment of a `pre-push` hook.
- [self] A rejected token stops the command and names the account. Cairn does not try another login.
- [unit] Background checks never open a dialog or a Keychain prompt; they fail quietly as in S-071.
- [self] With no account and no saved credentials, the password dialog works as today, and the error after a failed sign-in offers "Add Account…" with service, host and owner filled in.
- [unit] Removing an account during a push lets the push finish or fail; it does not switch to another login.
- [manual] An expired Azure DevOps token gives the rejected state, also when Azure answers with its sign-in page.
- [manual] Push to a private Azure DevOps and a private GitHub repository, each with git's saved login removed.
UX:
- Flow: Push -> done. Nothing new to click
- Surface: the existing Fetch, Pull and Push sheets and their error area
- States: rejected "GitHub didn't accept the token of <account>. It may have expired or lack permission." with "Edit Account…"; a missing Keychain token says the same with "Add Token…"
Notes: `tools/snap.sh` tests it with real git against `tools/git-https-server.py`, with Cairn as the helper. Files that Git LFS downloads during a checkout, reset or merge still use git's own login: those commands have no remote.
Status: done (tried with real Azure DevOps and GitHub accounts and a revoked Azure token, 2026-12-24; the check with git's saved login removed was skipped with a real host and only runs in `tools/snap.sh`)

### S-122 Know before a token expires
As the user, I hear that a token is about to expire before a push fails.
Swift: `Sources/GitCore/HostingAccount.swift`, `Sources/CairnMac/AccountsSettings.swift`
Depends: S-121
Screens: account-sheet
Acceptance:
- [unit] Cairn reads the date where the host tells it: GitHub from the `github-authentication-token-expiration` response header, GitLab from `personal_access_tokens/self`. It is read by Test Connection and when a new token is saved.
- [self] For hosts that do not tell the date, such as Azure DevOps, the account sheet has an optional "Expires" date and a "Never expires" checkbox, which turns the date off. Both can stay empty. A new token clears them.
- [unit] "Never expires" and an empty date both show no warning; the account row says "Never expires" only for the first.
- [unit] From 7 days before, the account row in Settings says "Expires in 5 days", and the first fetch, pull or push of the day shows one message with "Replace Token…". After the date it says "Expired".
- [unit] The date is only advice: Cairn still tries the token, as the date can be wrong.
- [self] When the host refuses the token, with or without a date, the command stops as in S-115 and offers "Replace Token…". After saving, "Try Again" runs the same command. Local commits and changes are untouched, and no other login is tried.
- [unit] If the date has passed the message says "The token of <account> expired on <date>."; otherwise it says the token may have expired or lack permission.
- [unit] After a refusal, background checks of that repository pause without a message until its token changes or a command the user starts succeeds.
- [unit] No date, no message. Accounts with browser sign-in never show it, as they renew themselves.
- [unit] The date is saved in `accounts.json`; checking it needs no request in the background.
- [snap] `account-sheet` with a date, and the account list with a token that expires soon and an expired one, light and dark.
UX:
- Flow: message -> Replace Token… -> Create Token… -> paste in the account sheet -> Save; or refused push -> Replace Token… -> Save -> Try Again
- Surface: toast (nothing is blocked) and the account row
Status: doing (left: the date of a real GitHub and GitLab token)
Notes: after a refused toast fetch there is no "Try Again"; it is in the Fetch, Pull, Push and Clone sheets.

### S-116 Sign in to GitHub in the browser
As the user, I sign in to GitHub in my browser and choose which repositories Cairn may use, instead of creating a token.
Swift: `Sources/GitCore/GitHubDeviceFlow.swift`, `Sources/GitCore/HostingAccount.swift`, `Sources/CairnMac/AccountsSettings.swift`
Depends: S-121, S-115
Blocked: needs the client ID of a **GitHub App** (not an OAuth app, which cannot be limited to chosen repositories), with Device Flow on. Permissions: Contents, Pull requests and Workflows read and write; Checks and Commit statuses read. No client secret is needed or shipped.
Screens: github-sign-in-sheet
Acceptance:
- [self] "Sign In with GitHub…" shows a one-time code with Copy, and opens GitHub's page only when the user clicks.
- [unit] It polls no faster than GitHub allows, and slows down when told to. Approved, denied, expired code, no network and cancel each end in their own state. Cancel saves nothing.
- [self] After sign-in, "Choose Repositories…" opens GitHub, where the user installs Cairn for all or selected repositories. The account shows which owners have Cairn installed, and says so when there are none.
- [unit] The access token lasts 8 hours and is renewed when needed, also by the credential helper during a push. Each renewal replaces the refresh token, so only one process renews at a time and the new pair is saved before it is used.
- [unit] No network during a renewal keeps the sign-in. Only a refresh token that GitHub refuses (unused for 6 months, or revoked) asks to sign in again.
- [unit] The user name comes from GitHub. Signing in again to the same user replaces the sign-in and adds no second account.
- [self] A repository Cairn may not use says "Cairn has no access to <owner>/<repository>." with "Choose Repositories…". An organization may have to approve first.
- [self] Pasting a token stays available for GitHub: it is the way for repositories of others where Cairn is not installed, and the only way for GitHub Enterprise and other hosts.
- [self] Removing the account links to the GitHub page where access is revoked, as removing it in Cairn does not do that.
- [manual] Sign in, choose one repository, push a change to `.github/workflows`; a second repository is refused.
- [snap] `github-sign-in-sheet` waiting, expired, denied and no repositories, light and dark.
UX:
- Flow: Add Account… -> GitHub -> Sign In with GitHub… -> Copy Code and Open GitHub -> approve -> Choose Repositories… -> the account appears. Escape cancels
- Surface: a step in the account sheet
- States: waiting; expired "This code has expired." with "Get New Code"; denied; waiting for an organization's approval
Status: todo

### S-117 Commit as the account
As the user, I give each account a name and email, so work commits never carry my personal address.
Swift: `Sources/GitCore/HostingAccount.swift`, `Sources/GitCore/RepositoryConfig.swift`, `Sources/CairnMac/CommitBox.swift`
Depends: S-114
Screens: account-sheet, local-changes
Acceptance:
- [unit] Order: the repository's own `user.name` and `user.email`, or ones set through `includeIf`; then the account's; then the global ones. Name and email are looked up separately.
- [unit] It applies to every command that creates a commit or an annotated tag: commit, amend, merge, pull, rebase, cherry-pick, revert and stash. Amend and rebase keep the original author.
- [unit] `includeIf` values count as global for git, so Cairn tells them apart by the file they come from.
- [unit] With several remotes, the account is that of the current branch's upstream, else of `origin`, else of the only remote.
- [unit] Nothing is written to git config.
- [unit] Both fields are optional; an account without them changes nothing. It works for SSH remotes too.
- [self] The commit box shows the name and email the commit will have, and where they come from on hover.
- The account sheet says that commits made in the terminal do not use this identity.
- [snap] `account-sheet` with an identity and `local-changes` with the author, light and dark.
UX:
- Flow: Settings > Git > Edit… -> Commit Name, Commit Email -> Save
- Surface: two fields in the account sheet; one quiet line in the commit box
- Several accounts that match with different identities: none is used, and the line in the commit box says to choose one.
Status: done

### S-118 Clone a GitHub repository from a list
As the user, I pick one of my GitHub repositories in the Clone sheet instead of pasting its URL.
Swift: `Sources/GitCore/AccountRepositories.swift`, `Sources/CairnMac/CloneSheet.swift`
Depends: S-115
Screens: clone-sheet
Acceptance:
- [self] The Clone sheet offers URL and each account. An account lists its own, shared and organization repositories, filtered as the user types.
- [unit] All pages are loaded; results show as they arrive, and closing the sheet stops the loading.
- [self] Choosing a repository fills in the URL and folder name. The user can switch between HTTPS and SSH, and the last choice is remembered.
- [unit] A pasted URL is matched as in S-114 and asks when several accounts match.
- [unit] With browser sign-in, the list has only repositories Cairn may use, and ends with "Choose Repositories…".
- [unit] The clone uses the account it was picked from, and the new repository keeps that account when Automatic would find another.
- [self] The list loads again with its reload button, when the token changes in Cairn, and when the user comes back to Cairn, as after changing the token on the host's page.
- [snap] Private repositories have a "Private" badge.
- [self] With no accounts the sheet looks as it does today, plus "Add Account…".
- [snap] `clone-sheet` with a list, no match, loading and an error, light and dark.
UX:
- Flow: Clone Repository… -> account -> type to filter -> arrows and Return -> Clone
- Surface: the existing Clone sheet
- States: loading; no repositories; no match; rejected token with "Edit Account…"; offline with "Try Again"
Status: doing (left: the "Choose Repositories…" row comes with S-116)

### S-119 Clone an Azure DevOps repository from a list
As the Azure DevOps user, I pick a repository of my organization in the Clone sheet.
Swift: `Sources/GitCore/AccountRepositories.swift`
Depends: S-118
Acceptance:
- [unit] Repositories of every project the token can read are listed under their project; the filter matches project and repository names.
- [unit] Disabled repositories are left out. Names with spaces give a working HTTPS and SSH URL.
- [self] An account without an organization asks for it, with "Edit Account…".
- [manual] List and clone with a real token that has only the permissions of S-123.
Status: doing (left: the [manual] check)

### S-120 Clone from a list on the other hosts
As the user of GitLab, Bitbucket, Gitea, Forgejo, Codeberg or Gitee, I pick a repository in the Clone sheet.
Swift: `Sources/GitCore/AccountRepositories.swift`
Depends: S-118
Acceptance:
- [unit] One adapter per host, tested with saved responses, including paging and self-hosted servers.
- [self] A host without an adapter offers only the URL field.
Status: todo

Not in M14: Microsoft sign-in for Azure DevOps (needed only where tokens are forbidden), browser sign-in for other hosts, importing `gh` or `glab` logins, sharing an account with git in the terminal.

## Settings

### S-111 Keyboard Shortcuts page in Settings
As the user, I can see every keyboard shortcut in one place and find one by name.
Swift: `Sources/CairnMac/KeyboardShortcuts.swift` (the table and the page), `CairnMacApp.swift`, `SettingsView.swift`, `SettingsSearch.swift`
Acceptance:
- [snapshot] Settings has a Keyboard Shortcuts page, last of the pages in the sidebar (Appearance, Git, Repositories, Tools, Keyboard Shortcuts), above About and Report a Bug.
- [snapshot] The page lists shortcuts in sections named after the menu bar (File, Edit, View, Window, Repository), then Local Changes, Commit Message and Conflict Editor for keys that only work there.
- [self] Every menu item with a shortcut in `CairnMacApp.swift` and every in-view shortcut listed on the page reads its key from one table; no `.keyboardShortcut("…")` literal is left for them, so the page and the menus cannot disagree.
- [self] No two entries in the same section share a key.
- [self] A search field on top of the page finds shortcuts by name, section or key ("stash", "⌘T", "shift return") and says when nothing matches.
- [self] Searching Settings for "push" shows "Push…" with "Keyboard Shortcuts › Repository"; choosing it opens the page with the row highlighted.
- [self] Help > Keyboard Shortcuts opens the page.
Differences from SourceGit: C# shows a Hotkeys window from the Help menu with fixed text; here it is a Settings page built from the same table the menus use. Not rebindable.
UX:
- Flow: Settings sidebar "Keyboard Shortcuts", Help > Keyboard Shortcuts, or Settings search by command name -> page scrolled to the section -> read; nothing to save, Back (⌘[) or another page leaves
- Surface: Settings sidebar page (a place people come back to); read-only form sections, no sheet or window
- States: always full (no empty state); about 60 rows scroll inside the form; a long command name wraps, the keys never wrap or truncate; a search hit gets the same highlight as other settings (S-075)
- Words: page and menu item "Keyboard Shortcuts"; section headers are the menu names; row = command name exactly as in its menu, without a changing part ("Fetch…", "Open in Editor", "Commit"), keys on the right in macOS glyph order ⌃⌥⇧⌘ ("⌘⇧↑" shown as "⇧⌘↑"); footer line "Shortcuts follow the menus. They can't be changed yet."
- Access: rows read by VoiceOver as "Push…, Shift Command Up Arrow" (spoken key names, not glyphs); keys are text, never an image; sidebar badge has the keyboard symbol and the row title, not color alone
Status: done

### S-113 Fast Actions: keys for the selected row
As the user, I can act on the selected stash, branch, tag, remote, commit or file from the keyboard.
Swift: `Sources/CairnMac/FastActions.swift`, `KeyboardShortcuts.swift`, `StashesView.swift`, `SidebarView.swift`, `LocalChangesView.swift`, `HistoryView.swift`, `CommitDetailView.swift`
Acceptance:
- [self] Stashes: ⌫ Drop… (or Delete N… for several), ↩ Apply…, ⇧↩ Pop. Branches: ⌫ Delete… (not the current branch), F2 Rename… (local), ↩ Checkout. Tags and remotes: ⌫ Delete…. Local Changes: ↩ Stage or Unstage, ⌫ Discard… (⌘⌫ too). History: ⇧⌘T New Tag…, ⇧⌘B New Branch…. Files: ⌘O Open File, ⌥⌘C Copy Full Path. ⌘C copies in all of them (the URL of a remote).
- [self] A click or an arrow key selects a tag and shows its commit in History. A click on a remote selects it and opens or closes it; the page that is open stays.
- [self] Sheets: ↩ confirms, ⌘↩ presses a red button (↩ alone does not), esc cancels. Each button shows its key while the mouse rests on it.
- [self] Keys typed in a filter field never reach a list, and no Fast Action shares a key with a menu command.
- [snapshot] Settings > Keyboard Shortcuts ends with the Fast Actions, one section per page: Sidebar, Local Changes, History, Stashes and Every Page.
- Every button that does the same as a Fast Action shows its key in its tooltip.
Differences from SourceGit: Space stays Quick Look, so only ↩ stages; ⌥⌘C instead of ⇧⌘C, as in Finder; ↩ on a stash or branch and ⇧↩ are new. Several tags cannot be deleted at once, and ↩ does nothing on a tag: checking one out detaches HEAD, so it stays in the menu.
UX:
- Flow: click or arrow to a row -> key -> the same sheet or action as its button or menu item -> Escape cancels the sheet
- Surface: none of its own; deleting always goes through the existing confirmation
- States: nothing selected, or a row that the filter or a closed section hides: the key does nothing
- Words: sections "Fast Actions: History" and so on; tooltip = what the button does, then the key: "Drop stash (⌫)"
- Access: keys are read by VoiceOver in words on the Settings page; context menus show them, except ↩ and ⇧↩, which choose the highlighted item in an open menu
Status: done

## SourceGit Parity Follow-ups

Tracked gaps identified during the SourceGit (`../sourcegit`) parity audit to implement later.

### S-059 Commit graph highlighting modes
As the user, I can highlight only the current branch, selected commits, or first-parent chains in the commit graph instead of rendering every lane at full emphasis.
Ref: Models/CommitGraph.cs (`CommitGraphHighlighting`, `PathHelper.Highlight`)
Swift: `Sources/GitCore/CommitGraph.swift`, `Sources/CairnMac/HistoryView.swift`
Acceptance:
- [unit] Support all 5 SourceGit highlighting modes (`All`, `CurrentBranchOnly`, `SelectedCommitsOnly`, `CurrentBranchAndSelectedCommits`, `SelectedCommitsOnlyFirstParent`) + `highlightExtraCommits`.
- [unit] Split unhighlighted paths into highlighted segments at `(lastX, lastY)` when merging into a highlighted branch.
Status: todo

### S-060 Diff amend-mode, file-history targets, CRLF raw bytes & LFS diff view
As the user, I can inspect amend-mode staged diffs, single/two-version file-history diffs, stage CRLF hunks without stripping `\r`, and read formatted Git LFS pointer diffs in the diff pane.
Ref: Commands/Diff.cs, Models/DiffOption.cs, Models/Change.cs (`ChangeDataForAmend`), Views/TextDiffView.axaml
Swift: `Sources/GitCore/TextDiff.swift`, `Sources/GitCore/LocalChanges.swift`, `Sources/CairnMac/DiffView.swift`
Acceptance:
- [unit] Amend-mode staged diff target: done in S-065. `FileHistory` `<sha>:<path>` diff target: done (`DiffTarget.fileVersions`, `FileHistory.diffTarget`). A renamed version diffs `<parent>:<old>` with `<sha>:<new>`; two selected versions compare with Swap, like C# `FileHistoriesCompareRevisions`.
- [unit] Preserve raw line bytes / CRLF endings on `TextDiffLine` for exact hunk/line patch generation: done (`TextDiffLine.raw`, tested for stage, unstage and discard in M8).
- [snap] Render `DiffResult.lfsDiff` (old/new OID and size) in `DiffView` instead of an empty diff placeholder: done in M9 (`LFSDiffView.swift`). Unlike C#, it shows the OIDs too, and a file moved out of LFS shows its text diff. The image preview of LFS images (`LFSImageDiff`) is not ported.
Screens: diff-lfs, file-history-compare
Status: done

### S-061 Commit search `IsMerged` status & autocomplete suggestions
As the user, I see whether searched commits are merged into the current branch and get live author and file-path autocomplete suggestions in the search bar.
Ref: ViewModels/SearchCommitContext.cs, Commands/QueryAuthors.cs, Commands/IsAncestor.cs, Commands/QueryCurrentBranchCommitHashes.cs
Swift: `Sources/GitCore/CommitSearch.swift`, `Sources/CairnMac/CommitSearchBar.swift`, `Sources/CairnMac/CommitSearchSuggestionList.swift`
Acceptance:
- [unit] Populate `isMerged` on commit search results (via `is-ancestor` for SHA, `true` for current-branch-only, and current-branch commit hash set for all-branches).
- [unit] Provide author (`>= 2` chars) and revision file-path (`>= 3` chars) autocomplete suggestions.
- [self] Down and Return use a suggestion; the merged status follows `HEAD` after a checkout.
UX:
- Flow: ⌘F > Author or File Path -> type -> Down and Return, or a click, uses a suggestion and searches -> arrows step through matches; Escape closes the suggestions first, then clears, then closes the search bar
- Surface: rows inside the search bar (completes the value being typed)
- States: no suggestion, no list; the current match says "Merged into main" or "Not merged into main"
- Words: "Merged into <branch>", "Not merged into <branch>"
- Access: the status has an icon and words; the list is labelled "Suggestions"
Screens: history-search, history-search-author, history-search-path
Differences from SourceGit: the status is words for the current match, not a check mark per result, and is refreshed when `HEAD` moves. At most 100 suggestions, file name matches first. Using one turns regular expressions off instead of escaping the text.
Status: done

### S-062 History filter single-mode enforcement, ref validation & Focus-on-Current-Branch
As the user, my history filters stay consistent when refs change and I can toggle Focus-on-Current-Branch (`HEAD <upstream>`) mode.
Ref: Models/HistoryFilter.cs, Models/RepositoryUIStates.cs (`UpdateHistoryFilters`, `BuildHistoryParams_FocusOnCurrentBranchMode`), ViewModels/Repository.cs
Swift: `Sources/GitCore/HistoryFilter.swift`, `Sources/CairnMac/HistoryFilterBar.swift`, `Sources/CairnMac/RepoModel.swift`
Acceptance:
- [unit] Enforce single `HistoryFilterMode` across active filters, validate filters against live refs (`isValid`), and support folder coverage / branch rename / prefix removal helpers.
- [unit] Support Focus-on-Current-Branch log arguments (`HEAD <upstream>`) and history flags (`--topo-order`/`--date-order`, `--reflog`, `--first-parent`, `--simplify-by-decoration`).
- [self] A branch checked out while filters include branches joins them; a deleted branch or tag takes its filter with it.
- [snap] A filter that matches nothing any more says "(not found)"; Focus names the branches shown and says the filters are paused.
UX:
- Flow: sidebar context menu > Include in History / Exclude from History -> chip in the filter bar -> × or "Clear Filters" removes it. Toolbar, View menu or ⌘K "Focus on Current Branch" -> bar says what is shown -> "Show All" or the same toggle goes back, filters intact
- Surface: toggle in the toolbar and View menu, bar above the commit list (changes one value on something on screen)
- States: missing ref "feature/removed (not found)"; nothing to list "No commit matches what History is limited to."; focus without upstream "Focused on main"; detached "Focused on HEAD"
- Words: "Focus on Current Branch", "Filters paused", "Show All", "Clear Filters"; View > Show in History > "Lost Commits", "First Parent Only", "Decorated Commits Only"; "Order Commits By" > "Date", "Topology"
- Access: the missing state has an icon and words, not only color; all commands are in the View menu
Screens: history-filtered, history-focus
Differences from SourceGit: a checkout keeps Focus on (C# turns it off), also follows checkouts made in Terminal, and marks folder filters that match nothing.
Status: done

### S-063 UI wiring for SourceGit parity fields (Workspaces, Avatars, File Tree)
As the user, I can configure per-workspace startup restore and default clone directory, force-refetch or set a local override for an author avatar, and toggle folder compaction in file trees.
Ref: ViewModels/Workspace.cs, ViewModels/ConfigureWorkspace.cs, Models/AvatarManager.cs (`SetFromLocal`), ViewModels/ChangeTreeNode.cs
Swift: `Sources/CairnMac/WorkspaceSheet.swift`, `Sources/CairnMac/LauncherModel.swift`, `Sources/CairnMac/AvatarStore.swift`, `Sources/CairnMac/CommitDetailView.swift`, `Sources/CairnMac/LocalChangesView.swift`
Acceptance:
- [self] `Workspace.restoreOnStartup` controls tab restoration on launch and `Workspace.defaultCloneDir` pre-fills Clone Sheet.
- [self] Author avatar context menu exposes "Reload Avatar" (`AvatarStore.forceRefetch`) and "Set Local Avatar…" (`SetFromLocal`); bundled offline defaults for `noreply@github.com` and `unrealbot@epicgames.com`.
- [self] File tree views expose a `compactFolders` toggle backed by preferences.
Status: todo

### S-064 Commit detail pane: one header, two-column Info, hunk and file navigation
As the user, I can read a commit, review its changes and browse its files without wasted space or reaching for the mouse.
Swift: `Sources/CairnMac/CommitDetailView.swift`, `Sources/CairnMac/RevisionFilesView.swift`, `Sources/CairnMac/DiffView.swift`, `Sources/CairnMac/UI/GlassControls.swift`, `Sources/GitCore/DiffStat.swift`
Acceptance:
- [unit] Commit line totals, message body, parent subjects, line count and hunk stepping (`CommitDetailPaneTests.swift`).
- [self] Clicking a folder in Files toggles it; ← and → collapse, expand and move between parent and child.
- [snap] `commit-detail`, `commit-detail-merge`, `history`, `revision-files` in light and dark.
UX:
- Flow: select a commit -> Info (⌥⌘1), Changes (⌥⌘2), Files (⌥⌘3) -> ⌥⌘↓/↑ steps hunks, ⌃⌘→/← steps changed files
- Surface: inline in the detail pane; commit and file actions in a `…` menu that opens the existing sheets
- States: line totals appear once git has counted them; a parent missing from a shallow clone shows its SHA only; no hunk buttons for binary files
- Words: "View Changes", "Next Hunk", "Next Changed File", "Expand All", "Collapse All"
- Access: every icon has a label and tooltip; `+`/`-` signs accompany the colors; copying shows a checkmark
Status: done

## Later

- AI assistant for commit messages (AIAssistant, GetFileChangeForAI): needs an API key setup.
- SSH key generator and helper (SSHKeyGenerator, SSHKeyHelper).
- Conflict editor extras (MergeConflictEditor): Go to Line and the minimap.
- Merge multiple branches at once from the sidebar (MergeMultiple); from History it is S-079.
- Push up to a chosen commit or to a new remote branch (PushRevision, PushToNewBranch).
- Word wrap and hidden symbols in diffs.
- Compare: commits unique to each side.
- Reword, squash, fixup and drop from a commit's menu (InteractiveRebasePrefill).
- Pinned branches; sort branches and tags by date.
- Restore single files from a stash.
- Branch descriptions (EditBranchDescription).
- Localization (src/Resources/Locales).

### S-112 Actions for each branch and tag of a commit
As the user, I can copy the name of a branch or tag in History and act on it there, without looking for it in the sidebar.
Swift: `Sources/CairnMac/RefMenus.swift`, `Sources/CairnMac/HistoryView.swift`, `Sources/CairnMac/RefListView.swift`
Acceptance:
- [e2e] The menu of a commit starts with a submenu for each branch and tag, with the actions of the sidebar.
- [e2e] Above five it ends with "All Branches and Tags…".
- That item opens the "+N" list. A commit without "+N" shows all its branches and tags in the menu.
- [e2e] Copy has "Copy Branch Name" or "Copy Tag Name", or one "Copy “name”" for each of several.
- [e2e] A right-click on a badge opens the menu of that branch or tag, never the one clicked before.
- [e2e] "Checkout <branch>" is only there when one branch can be meant.
- Badges in the "+N" list have the same menu. A sheet opened from it closes the list.
UX:
- Flow: right-click a badge -> Copy Name; or right-click the commit -> branch -> action
- Surface: context menu (actions on something on screen)
- Words: "Copy Branch Name", "Copy Tag Name", "Copy “main”", "All Branches and Tags…"
- Access: the menu of the commit has every action, so the badge menu is only a shortcut
Status: done

## Dropped

- Custom window caption buttons (CaptionButtons): macOS has its own title bar.
- Windows and Linux native code (Native/Windows.cs, Native/Linux.cs): macOS only.
