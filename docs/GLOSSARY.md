# Glossary

One name per idea. Use these words in buttons, menus, titles, tooltips and errors. Wording follows the C# app's `en_US.axaml` unless macOS has its own word.

| Term | Means | Not |
| --- | --- | --- |
| Repository | A git working folder opened in the app | repo (in UI text), project, folder |
| Local Changes | The page with unstaged and staged files | working copy, status, workspace |
| Unstaged | Changes not yet in the index | modified, pending |
| Staged | Changes in the index, ready to commit | added, indexed |
| Stage / Unstage | Move a file into / out of Staged | add, remove, track |
| Commit (verb) | Record staged changes with a message | save, check in |
| Commit (noun) | One entry in history | revision (except in "Compare Revisions"), changeset |
| Amend | Replace the last commit. While it is on, Staged shows everything the new commit will contain | edit commit, rewrite |
| Discard | Throw away local changes to files; cannot be undone | revert, reset, restore |
| Diff | The line-by-line changes of one file | patch, delta |
| History | The commit list with graph | log, timeline |
| Branch | A local or remote branch | ref |
| Remote | A named remote repository, e.g. origin | server, upstream |
| Upstream | The remote branch a local branch tracks | tracking branch (in UI text) |
| Fetch | Download remote changes without touching local branches | sync, refresh |
| Pull | Fetch, then merge or rebase into the current branch | update, sync |
| Push | Upload local commits to a remote branch | publish, upload |
| Ahead / Behind | Commits the branch has that its upstream lacks / lacks that upstream has | outgoing, incoming |
| Pull Request | A request on a Git host to merge a branch, shown as #123 | PR (in UI text) |
| Merge Request | The same on GitLab, shown as !123 | pull request (on GitLab) |
| Credentials | Password, token or SSH passphrase git asks for | login, auth |
| Account | A user on a Git host, added in Settings, with its access token in the Keychain | profile, login |
| Access Token | The secret an account signs in with, pasted or received from browser sign-in | PAT, API key |
| Git's Saved Credentials | What git's own credential helper has stored; used when no account matches | saved login |
| Graph | Colored branch lanes and commit dots drawn beside commit subjects in History | tree, network, diagram |
| Filter (History) | A branch, folder or tag that History includes or excludes | rule, query |
| Focus on Current Branch | Show only the current branch and its upstream in History | solo, isolate |
| Lost Commits | Commits only the reflog still reaches | dangling, orphaned |
| Merged into | The current branch contains this commit | reachable, in branch |
| HEAD | The commit currently checked out in the Repository, shown with a double-ring dot | current commit, active commit |
| Checkout | Switch HEAD to a local Branch, or create a local tracking Branch from a remote Branch | switch to, activate, open branch |
| Tag | A named pointer to a Commit, either lightweight or annotated with a message | label, release, version |
| Merge | Combine another Branch into the current Branch | join, combine, integrate |
| Stash | A saved snapshot of local changes stored off the branch so you can restore it later | shelf, shelve, savepoint |
| Recent (repositories) | The 5 repositories opened last, at the top of the welcome page | history, latest |
| New Tab | The sheet (⌘T, +) that picks a repository to open in another tab; with no tab open, the welcome page | launcher, picker, home |
| Recent (messages) | The last commit messages used in a repository | history, previous |
| Contained in | The Branches and Tags that have this Commit in their History | reachable from, relation |
| Squash | Join several consecutive Commits into one, in Interactive Rebase | combine, fold |
| Cherry-Pick | Apply the changes from one or more existing Commits onto the current Branch | copy commit, transplant |
| Revert | Create a new Commit that undoes the changes of an earlier Commit | undo, rollback, discard |
| Conflict | A file whose changes from two commits overlap and must be resolved before continuing | clash, collision |
| Mine | The side of a Conflict already on the current Branch; in a Rebase, the Branch being rebased onto | ours, local, current |
| Theirs | The side of a Conflict being brought in; in a Rebase, the Commit being moved | remote, incoming |
| Result | What the file will contain after its Conflicts are resolved | output, merged |
| Resolve | Choose what a Conflict becomes: Mine, Theirs, both, or single lines of them | fix, accept |
| Reset | Move the current Branch pointer to another Commit, optionally changing staged and working files | rollback, rewind |
| Rebase | Reapply commits from the current Branch on top of another Branch or Commit | replay, graft |
| Hunk | One contiguous block of changed lines and surrounding context inside a Diff | chunk, block |
| Ignore | Add a file or pattern to `.gitignore` or `.git/info/exclude` so Git stops tracking it as untracked | hide, exclude |
| Assume Unchanged | Tell Git's index to skip checking a tracked file for local modifications until unmarked | freeze, skip worktree |
| Patch | A `.patch` file containing formatted diff hunks that can be saved from changes or commits and applied to a repository | diff file, changeset file |
| Archive | A `.zip` snapshot exported from a Commit, Branch, or Tag without Git metadata | export, bundle |
| Git LFS | Git Large File Storage for tracking, transferring, and locking large binary assets | LFS storage, large files |
| Git Flow | A branching workflow using production, development, feature, release, and hotfix branches | flow, branching model |
| Custom Action | A user-defined shell command with placeholders (`${REPO}`, `${BRANCH}`, `${SHA}`, etc.) run on a Repository, Commit, Branch, Tag, Remote, or file | script, hook, macro |
| Statistics | The page with commit activity, authors and hotspots over Week, Month, Year, or All time | analytics, metrics, insights |
| Activity (Statistics) | Commits per day over the last 12 months, as a heatmap | contributions, calendar |
| Commit Times | Commits by weekday and hour | punch card, schedule |
| Hotspots | The files, folders and file types changed in the most commits | churn, top files |
| Active Days | Days with at least one commit | working days |
| Bisect | Binary search across Commit history marking commits Good, Bad, or Skip to isolate the first bad commit | binary search, bug hunt |
| Conventional Commit | A structured Commit message following `type(scope)!: description` with optional body, breaking change, and issue footer | structured commit, semantic commit |
| Reflog | The local log of HEAD movements (`HEAD@{n}`) used to inspect and recover lost commits or branches | reference log, undo log |
| Signature | A cryptographic GPG, SSH, or X.509 signature on a Commit verifying the signer and key validity | GPG badge, verification tag |
| Workspace | A named set of open Repository tabs with its own accent color that can be switched and restored as a group | tab group, session, profile |
| Command Line Tool | The bundled `sgit` executable that opens a Repository or folder in SourceGit from Terminal via `sourcegit://` | shell helper, launcher script |
| Quick Look | macOS preview panel (`Space`) for inspecting a working-tree file in Local Changes or a historical blob in Commit Files | file viewer, pop-out preview |
| Open in SourceGit | Finder Services menu action that opens a selected folder (or a file's parent folder) as a Repository tab in SourceGit | send to SourceGit, open folder |
| Command Palette | Quick-jump sheet (`⌘K`) for running actions, switching tabs or workspaces, checking out branches, and opening files or repositories | quick open, launcher modal |
| Find in Diff | Inline search bar inside the Diff viewer (`⌘F` / `⌘G` / `⌘⇧G`) that highlights and steps through matching lines | diff search, grep diff |
| Force Push | Push that replaces the remote branch, refused when the remote has commits yours never included | overwrite remote, push -f |
| Overwrite | Move an existing local branch to another commit, dropping what only it held | replace, force, reset branch |
| SSH Key | The private key file a Remote uses to sign in | identity, credential file |
| Sign Off | Add a Signed-off-by line with your name to a Commit | sign (that is Signature), certify |
| Skip Hooks | Commit without running the Repository's commit hooks | no-verify, bypass |
| Reset Author | Make yourself the author of the Commit being amended | take over, change owner |
| Recover Lost Work | The sheet (⌥⌘Z) listing the Copies Cairn saved before actions that remove work, and putting them back | time machine, backups, history, undo history |
| Copy | What Recover Lost Work saves before one action: files of a worktree, and the commits of a branch or stash it removes | snapshot, backup, checkpoint |
| Restore | Write a Copy's files back into the worktree, or put its branch or stash back | recover (that is the feature), revert, undo |
| New Branch | The menu action that makes a Branch from a Branch, Tag, Commit or Stash | Create Branch, Branch from |
| Fast Action | A key that acts on the selected row of the focused list, such as ⌫ on a Stash | hotkey, quick action |
| Show in Finder | Open Finder with the file or folder selected | Reveal in Finder, Explore, Open Folder |
| Fast-Forward | Move a Branch to its Upstream when it only lacks the Upstream's Commits | update, sync, catch up |
| Worktree | A second checkout of the same Repository in another folder | working tree (in menus), clone, copy |
| Reword | Change only a Commit's message, in Interactive Rebase | edit message, rename commit |
| Fixup | Join a Commit into its parent and drop its message, in Interactive Rebase | squash (that keeps both messages), meld |
| Drop | Remove a Commit from the Branch, in Interactive Rebase; for a Stash, delete it | delete commit, skip |
| New Tag | The menu action that makes a Tag on a Commit | Create Tag, Add Tag |
| Keyboard Shortcuts | The Settings page listing every shortcut, and the Help menu item that opens it | Hotkeys, Key Bindings, Keymap |
