# Changelog

What changed for people who use Cairn. Versions follow [Semantic Versioning](https://semver.org); before 1.0, any version may change how things work.

## Unreleased

### Added

- Right-click a commit in History for a menu of actions for each of its branches and tags, and to copy their names. Right-click a branch or tag label for its own menu
- Accounts in Settings > Git sign in to fetch, pull, push and clone over HTTPS, also with several accounts on one host. Repository settings choose another account. An account you added earlier, only for avatars, signs in too: give its token the permissions the account sheet lists, or choose Git's Saved Credentials for the repository
- After you push a new branch, Cairn offers to create a pull request in the browser
- The sidebar lists the pull requests of a GitHub or Azure DevOps repository with their checks and reviews, and branches and commits show the number of their open pull request. Private repositories need an account in Settings > Git
- Remotes whose server is a name from your `~/.ssh/config`, such as `git@github-work:…`, are recognized as GitHub, GitLab and so on: for pull requests, links to the website, avatars and accounts
- A pull request on GitHub or Azure DevOps opens as a page in Cairn: the description, checks, reviewers and the whole conversation. You can comment, edit the title and description, switch between draft and ready, close and reopen
- The page of a pull request has its commits and changed files, in the same diff viewer as your own commits. Choose all changes, one commit or what is new since your last review, and mark files as viewed with V: a file that changes later loses its mark
- Review a pull request in Cairn: approve, request changes or comment (⇧⌘R). Cairn warns when new commits were pushed since you loaded the changes
- Comment on lines of a pull request: click or drag over the line numbers in Files, answer and resolve conversations, suggest a change, and send all comments with your review
- Merge a pull request in Cairn, or see what blocks it: choose the method and the message, let the host merge when the checks pass, and delete the branch
- Check out a pull request from the sidebar or its page, also from a fork and in a new worktree. When the author allows edits, you can push to it. Check Out and Resolve gets the conflicts of a pull request into Cairn
- Create a pull request in Cairn: from a branch menu, ⌘K or after a push. The title and description come from your commits and the repository's template, you choose reviewers, assignees and labels, and Cairn pushes the branch first when needed. Hold ⌥ in the menu to use the browser
- Create Pull Request… also fills in the target branch on GitLab, Azure DevOps, Bitbucket, Gitea, Forgejo and AWS CodeCommit, goes to the original repository when you work in a fork with a remote named `upstream`, and is called Create Merge Request… on GitLab
- On Azure DevOps, the page of a pull request shows its linked work items and can link another. Pull requests there need a token that also has Project and Team (Read) and Work Items (Read & Write)
- Clone Repository lists the repositories of a GitHub or Azure DevOps account, with a badge on private ones
- An account can have a commit name and email for its repositories. The commit box shows who a commit will be from
- The account sheet says which permissions a token needs and, for GitHub, GitLab and Azure DevOps, which ones it has or lacks as far as the host tells. A new token is checked when you add the account. Cairn warns 7 days before a token expires
- Icons on the main actions of the commit, branch and tag menus
- Keys for the selected row, such as ⌫ to drop a stash or delete a branch, tag or remote, ↩ to stage a file or check out a branch, and F2 to rename a branch. Settings > Keyboard Shortcuts lists them by page, and buttons show them while the mouse rests on them
- Repository > Git LFS > Install Hooks sets up Git LFS in a repository, also when it was cloned without the hooks
- Tags and remotes can be selected in the sidebar
- ⌘↩ presses the red button of a sheet, such as Discard Changes
- A search field in Settings > Keyboard Shortcuts
- Settings > Appearance > Show pictures of authors: when off, Cairn does not look authors up at Gravatar, Libravatar or the hosting service
- Fetch and Prune in the menu of a remote show a spinner on its row, and Prune says how many branches it removed

### Changed

- Sheets look the same everywhere: fields, menus and rows have one size, and the icon at the top is easier to read
- Delete Remote is confirmed with ⌘↩, no longer with ↩ alone
- Commits and files are selected as soon as you press the mouse button, not when you let it go
- Scrolling History is smoother: each commit takes about a quarter less work to draw
- Switching between tabs is about twice as fast, and each tab keeps its own place in History: scrolling one used to scroll the next
- Tabs you are not looking at no longer refresh on every file change: their number of changes updates within about 10 seconds, and the rest when you go back to them
- While you work in another app, Cairn refreshes every 10 seconds at most, so a build no longer keeps it busy. It catches up as soon as you go back to it

### Fixed

- Links to the website work for remotes that use SSH over port 443 (`ssh.github.com`, `altssh.gitlab.com`)
- Showing more, fewer or all lines of a diff no longer jumps to another change when the pointer is over the diff
- A long branch, remote or account name no longer pushes a sheet out of its margins
- Recover Lost Work could fill the disk when a repository has thousands of large untracked files. It now writes files ahead only when the changes are under 200 MB together, and deletes leftovers of repositories without copies
- A damaged settings file no longer loses the list of repositories or the settings for good: Cairn keeps a copy next to it, ending in `.corrupt`. A damaged list of hosting accounts is left as it is, and Settings says so
- The main area stayed light when Cairn switched to dark while open
- A custom action could stay on “running” after its program had finished
- While a repository was opening, History said “No Commits” and Local Changes said “No Local Changes”. They now say that they are loading, if it takes a moment
- A repository opened from the Welcome window was drawn and loaded twice, which made the app slower and use more memory
- The app froze for over a second on each refresh after scrolling far down in History
- Dropping or popping a stash could pick another one when a stash was made or dropped outside Cairn in the meantime
- ⌘+ did not zoom in on keyboards where + is typed with Shift
- In the Activity graph of Statistics, weeks with a month name above them had bigger squares than the others

## 0.5.1 - 2026-12-23

### Added

- Settings > About > Get nightly builds: updates with the newest changes, before they are released

## 0.5.0 - 2026-12-20

### Added

- Settings > About, with the version, links and updates
- Settings > Report a Bug, which fills in a GitHub issue for you
- Update check and installation inside the app
- `+N` on commits with many branches and tags, with a list you can filter
- View > Zoom In, Zoom Out and Actual Size (⌘=, ⌘-, ⌘0) make text and everything around it bigger or smaller, from 80 % to 150 %
- Statistics is now a page in the sidebar (⌘4, also in ⌘K): an activity heatmap, commit times, each author's numbers and the most changed files, folders and file types

### Changed

- Local Changes and commit details share one look: file names come before their folders, one filter bar works on both lists, staging has buttons with words, and the file list keeps its width
- Binary files and Git LFS objects show how much their size changed

### Fixed

- Focus on Current Branch showed only commits that carry a branch or tag
- The header of binary files and submodules floated in the middle of the diff pane
- Nothing told you that the repository is clean, or that several files are selected
- Fetching from all remotes ignored the SSH key of each remote
- Commit and Push with nothing staged did not push; it can now also make an empty commit or stage only the selected files
- Discard All left the folder of a moved submodule behind
