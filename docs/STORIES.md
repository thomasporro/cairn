# User stories

Backlog for porting SourceGit (`../sourcegit`, v2026.25) to SwiftUI.
Each story names the C# files to port (`Ref:`), relative to `../sourcegit/src`. Keep the same git arguments and output parsing as the C# command.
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
- [self] LFS menu only shows when the repo uses LFS.
UX:
- Flow: when the Repository uses Git LFS, Repository > Git LFS submenu offers Track Pattern…, Locks…, Fetch, Pull, Push, and Prune; Local Changes file context menu also offers Git LFS > Track / Lock / Unlock
- Surface: conditional Repository submenu + sheets (`LFSTrackSheet` 480 pt, `LFSLocksSheet` 640 pt) routed through `RepoSheet`
- States: LFS menu hidden when repo does not use LFS; Locks sheet shows loading spinner, empty "No LFS Locks", or list with Unlock / Force Unlock; git errors shown inline
- Words: "Git LFS", "Track Pattern…", "Locks…", "Git LFS Locks", "Unlock", "Force Unlock", "Track with Git LFS"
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
- [unit] Copy as Patch from a commit diff gives a patch that `git apply --check` accepts on the parent.
- [unit] A stash's Save as Patch… includes its untracked files (`stash^3`).
Status: todo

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

## Dropped

- Custom window caption buttons (CaptionButtons): macOS has its own title bar.
- Windows and Linux native code (Native/Windows.cs, Native/Linux.cs): macOS only.
