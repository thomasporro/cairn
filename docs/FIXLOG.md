# Fix log

## 2026-12-23 A custom action could stay on "running" after its program ended
Symptom: `swift test` hung in `CustomActionTests`; in the app the sheet would never finish.
Cause: `Process.waitUntilExit` ran after an `await`, on another thread than the one that started the program, and missed its exit.
Fix: `CustomActionRunner` waits for `terminationHandler`.
Rule: After an `await`, never call `waitUntilExit`; use `terminationHandler`.

## 2026-12-23 Sheet row labels wrapped vertically beside pop-up controls
Symptom: “Remote Branch” in the Pull sheet wrapped one character per line.
Cause: the pop-up’s intrinsic width compressed the flexible label column in `SheetRow`.
Fix: keep row labels at their natural horizontal size.
Rule: Keep a sheet row's short label readable beside fixed-size pop-up controls.

## 2026-12-14 Conflict card off the 4 pt grid
Symptom: `working-copy-conflict` layout check failed: `conflictCard` started 99 pt into `conflictDetail`.
Cause: a content-sized card centered horizontally in a column whose width is not a multiple of 8 lands on odd points; M4 layout changes moved the column width.
Fix: the card spans the area width (`.frame(maxWidth: .infinity)`) and centers its own content.
Rule: Never grid-probe a content-sized view that is centered in a resizable column; probe a full-width container instead.

## 2026-12-14 History columns shifted on a repo with long branch names
Symptom: opening github.com/pingdotgg/t3code (7,286 branches, CI refs like `origin/factory/pr-55759-a1797257746`) misaligned Author/Date/SHA per row; ref capsules overflowed left over the graph.
Cause: ref capsules used `.fixedSize(horizontal: true)`, so graph + refs could be wider than the Subject column and the row HStack shifted the fixed-width columns.
Fix: refs truncate in the middle (with a tooltip) and the Subject column clips (`minWidth: 0` + `.clipped()`).
Rule: Never `fixedSize` user-provided text inside a column of a table-like row. Check big real repos with `APP_SNAPSHOT_REPO=<path> APP_SNAPSHOT_PAGES=real-repo tools/snap.sh`.

## 2026-12-15 Sidebar folder expand animation skips when scrollbar appears (open)
Symptom: expanding a folder in `SidebarView` snaps open without animating when the expanded height crosses the sidebar viewport height and triggers the vertical scrollbar to appear.
Cause: AppKit's `NSScrollView` backing SwiftUI `List` runs a synchronous `tile()` layout pass when toggling `hasVerticalScroller` from hidden to visible (especially with non-overlay/legacy scrollbars or when a mouse is connected), narrowing the `NSOutlineView` width mid-animation and aborting the in-flight disclosure slide.
Mitigated: isolated `expandedNodes` / `collapsedSections` on `RepoModel` and `SectionCollapseAllButton` so expanding a folder no longer invalidates `SidebarView.body` or sibling folders.
Next ideas: test forcing overlay scroller style or an AppKit `NSOutlineView` wrapper if/when we revisit sidebar scrolling; deferred for now to keep system scroll bars untouched (`mac-design`).

## 2026-12-16 A diff on screen went stale when the file changed on disk
Symptom: after editing a file outside the app, Stage Hunk worked from the old diff and failed or staged old lines.
Cause: the diff reloaded only when the path or the status letter changed, and an edited file stays "M".
Fix: `RepoModel.localChangesRevision` goes up on every status refresh and is part of the key for local diffs.
Rule: Key a view of working-tree content on the refresh, not on the path.

## 2026-12-16 Stage All marked files with conflict markers as resolved
Cause: every unstaged file went to `git add`. SourceGit skips conflicted files until the markers are gone.
Fix: `ConflictCommand.stageable`, used by every staging path; commit with auto-stage refuses while conflicts remain.
Rule: `git add` on a conflicted file means "resolved". Check the file before adding it.

## 2026-12-16 CRLF output was never split into lines
Cause: Swift treats CRLF as one `Character`, so `split(separator: "\n")` finds nothing to split.
Fix: `String.gitLines()` splits on bytes; hunks are applied from raw bytes.
Rule: Parse git output with `gitLines()` and paths with `cUnquoted`, never with `split(separator: "\n")`.

## 2026-12-16 Paths with brackets staged other files too
Cause: git reads `[id].txt` as a pattern.
Fix: `Staging.literal` (`--literal-pathspecs`) on every command that takes picked paths.
Rule: A path the user picked is a name, not a pattern.

## 2026-12-16 Commits took files hidden by the filter, or landed on no branch, without asking
Cause: the port left out two confirmations of C# `WorkingCopy.CommitAsync`.
Fix: `CommitWarnings` + the "Commit Anyway?" dialog; the empty-commit dialog shows the same warnings.
Rule: Commit from the UI through `confirmThenCommit`, never `performCommit` directly.

## 2026-12-16 Checkouts left detached commits behind without asking
Cause: the port left out the C# `Checkout.WarnLostCommits` check.
Fix: `RepoModel.confirmLeavingCommits(for:)` before every checkout, including tags and the reflog.
Rule: Call it before any new action that moves a detached HEAD.

## 2026-12-16 Failed actions were only reported in History, and hid its commit list
Cause: actions wrote to `RepoModel.error`, which only History shows, in place of the commits.
Fix: `showFailure` puts up a toast over any page. `error` is only for a repository that can't load.
Rule: Report a failed action with `showFailure`, or inside the sheet that started it.

## 2026-12-16 Unstage Hunk failed on deleted files and left added files empty
Cause: the reversed patch had no `deleted file mode` header, so git looked for a file that is not in the index; an added file without its lines was kept as an empty file.
Fix: `PatchGenerator` writes the header, and `ApplyCommand.apply(lines:of:)` unstages the file when its last added line goes.
Rule: Test hunk actions on added and deleted files, not only on modified ones.

## 2026-12-16 A background fetch made force push overwrite unseen commits
Cause: `--force-with-lease` compares with the remote-tracking branch, which any fetch moves.
Fix: `--force-if-includes`, but only when the remote-tracking branch has a reflog and both branches have the same name: git refuses every push otherwise, also in a fresh clone.
Rule: Test force push options in a fresh clone and with `core.logAllRefUpdates=false`.

## 2026-12-16 "Sign tags with GPG" did nothing for tags made in Cairn
Cause: Create Tag always passed `--no-sign`, which beats `tag.gpgsign`.
Fix: annotated tags pass no flag, so git follows the setting. Lightweight tags can't be signed.
Rule: A flag on the command line beats the config. When the app has a setting for it, leave the flag out.

## 2026-12-17 Mine and Theirs were swapped on the conflict card during a rebase
Symptom: the card named the branch being rebased as Mine, but Use Mine kept the lines of the branch it is rebased onto.
Cause: the card showed the labels of the "Rebase in progress" banner, which are the head and the base, not the sides.
Fix: `ConflictCommand.sideLabels` reads `onto` and `stopped-sha`, like C#.
Rule: Test what Mine and Theirs put in the file against what they are called, also during a rebase.

## 2026-12-17 Unstaging or discarding half of a changed last line joined two lines
Symptom: with no newline at the end of either version, restoring only the old last line gave `endEND`.
Cause: the patch marked a line in the middle of the file as having no newline. C# does the same.
Fix: `PatchGenerator.body` gives such a line its newline back.
Rule: Test line patches on files without a newline at the end.

## 2026-12-17 Everything waits forever with many git commands at once
Symptom: `swift test` hung with no CPU use; all 64 GCD workers sat in `Git.runCapture`.
Cause: each run held a GCD worker while it waited for a second one to read stderr. With 64 runs at once none was left.
Fix: `Git.readOnOwnThread` reads the pipes on a thread outside GCD.
Rule: Never block a GCD worker on work that needs another GCD worker.

## 2026-12-17 Focus on Current Branch hid most commits
Symptom: with Focus on, History listed only commits that carry a branch or tag.
Cause: Focus always added `--first-parent --simplify-by-decoration`. In SourceGit (`BuildHistoryParams_FocusOnCurrentBranchMode`) those are separate options.
Fix: Focus only limits the log to `HEAD` and its upstream. The test asked for a superset and passed with commits missing; it now compares the whole list.
Rule: Compare the complete list of commits in a history test, not a subset.

## 2026-12-17 Check against SourceGit: commands and the decisions around them
Compared the git arguments of every command, and the steps of checkout, branch, pull, push, fetch, merge, stash, tag, discard, commit, filters and submodules.
- Fetch from all remotes in the sheet ran `git fetch --all`, so a remote with its own SSH key used the default one. It now goes remote by remote, like the quick and the background fetch.
- Commit and Push with nothing staged asked what to stage and then forgot the push. An empty commit, and staging only the selected files, could not be chosen at all.
- Discard All left the new folder of a moved submodule behind.
Left as it is: SourceGit hides changes that are only line endings (`--ignore-cr-at-eol`) by default; Cairn shows them, because hunks are staged byte for byte.
Rule: When a command has one entry point that loops and one that does not, they drift. Keep one.

## 2026-12-23 Panes stayed light when the app turned dark
Symptom: after a change from light to dark while Cairn is open, Local Changes, Stashes and the diff stayed white next to a dark sidebar.
Cause: `RecentPanes` hands its hosting views a copy of the environment. SwiftUI updates a view only for the values it reads, and copying `context.environment` reads none.
Fix: `RecentPanes` reads `colorScheme` itself. A dark snapshot of Local Changes is now checked.
Rule: A pane that reads another environment value that can change while it is open needs that value read in `RecentPanes` too.
