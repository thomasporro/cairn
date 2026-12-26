<div align="center">

<img src="docs/images/icon.png" alt="Cairn app icon" width="112" height="112" />

# Cairn: a native Git client for Mac

**A free, open-source Git GUI for macOS, written in Swift and SwiftUI.**  
History · Local Changes · Diffs · Branches · Remotes · Conflicts

![macOS 26+](https://img.shields.io/badge/macOS-26%2B%20(Apple%20Silicon)-5856D6?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Status: beta](https://img.shields.io/badge/status-beta%200.5-FF9500)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

[Install](#install) · [Tour](#tour) · [Features](#features) · [FAQ](#faq) · [Building](#building) · [Contributing](#contributing)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/images/history-light.png" />
  <img src="docs/images/history-light.png" alt="Cairn Git client for macOS: History page with the commit graph, branches and commit details" width="100%" />
</picture>

</div>

<br />

Cairn is a fast, native Git GUI for Mac. It started as a port of [SourceGit](https://github.com/sourcegit-org/sourcegit) and runs the `git` you already have installed. It keeps SourceGit's git commands and adds what a Mac app should have: one window with tabs, a command palette, and a way back when a command throws work away.

- **Native macOS** — SwiftUI and AppKit, Liquid Glass, light and dark, zoom from 80 % to 150 %, VoiceOver labels.
- **Plain git underneath** — Every action is a `git` command you can read in the command log, with its arguments, output, exit code and duration.
- **Undo for lost work** — Before discarding, resetting, deleting a branch or force pushing, Cairn saves a copy you can restore for 7 days.
- **From the terminal** — `cairn .` opens the repository you are in.

> [!NOTE]
> **Beta (0.5).** Cairn already does nearly everything SourceGit does, and before any command that throws work away it saves a copy you can restore. Logins to remotes, hosting accounts, Git LFS servers and signed commits are the newest parts, so if anything there feels off, please [open an issue](https://github.com/thomasporro/cairn/issues). Pull requests are next: see [docs/STORIES.md](docs/STORIES.md).

---

## Install

### Install with Homebrew

There is no public release yet. From the first one on:

```sh
brew install --cask thomasporro/tap/cairn
```

This installs `Cairn.app` in `/Applications`, links the `cairn` command into your `PATH`, and clears the download quarantine. Cairn then updates itself.

Cairn needs **macOS 26 or later** on Apple Silicon, and Git.

> [!NOTE]
> Cairn is not signed with an Apple Developer ID or notarized. If macOS still blocks the first launch, run:
> ```sh
> xattr -dr com.apple.quarantine /Applications/Cairn.app
> ```

---

## Tour

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/working-copy-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/working-copy-light.webp" />
        <img src="docs/images/working-copy-light.webp" alt="Local Changes with unstaged and staged files, a diff with Stage Hunk, and the commit message box" />
      </picture>
      <br />
      <strong>Local Changes</strong><br />
      <sub>Stage files or single hunks, write the commit, amend, sign off, or pick a recent message.</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/command-palette-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/command-palette-light.webp" />
        <img src="docs/images/command-palette-light.webp" alt="Command palette (⌘K) over the History page" />
      </picture>
      <br />
      <strong>Command Palette (⌘K)</strong><br />
      <sub>Actions, branches, files and repositories in one search field.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/conflict-editor-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/conflict-editor-light.webp" />
        <img src="docs/images/conflict-editor-light.webp" alt="Resolve Conflicts with Mine and Theirs side by side above the result" />
      </picture>
      <br />
      <strong>Resolve Conflicts</strong><br />
      <sub>Take a whole side, both, or single lines from either; Cairn won't save over a file that changed on disk.</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/interactive-rebase-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/interactive-rebase-light.webp" />
        <img src="docs/images/interactive-rebase-light.webp" alt="Interactive Rebase with pick, reword, squash and drop for each commit" />
      </picture>
      <br />
      <strong>Interactive Rebase</strong><br />
      <sub>Reorder by dragging, then pick, reword, edit, squash, fixup or drop with one key.</sub>
    </td>
  </tr>
</table>

---

## Features

### Commit history and graph

- Commit graph with branches and tags on each row, search by message, author, file or SHA, and filters that follow renames.
- Blame, file and folder history, comparing any two revisions or a revision with the working tree, and browsing files at a revision.
- Select several commits to cherry-pick, squash, export as patches or copy.

### Staging, commits and diffs

- Stage files or single hunks, amend, stash, discard, `.gitignore` and assume-unchanged.
- Unified or side-by-side diffs, find in diff, more or fewer lines of context, image comparison (side by side, swipe, blend), and old and new Git LFS objects.
- A conflict editor in the app, including conflicts from putting a stash back.

### Branches, merges and remotes

- Merge, rebase, interactive rebase, cherry-pick, revert, reset, bisect and reflog.
- Clone, fetch, pull and push with lease; Pull and Push counts in the toolbar, checked with `git ls-remote` and no password prompts.
- Credentials through a Mac dialog (`GIT_ASKPASS` / `SSH_ASKPASS`), and an SSH key per remote.

### Repositories, tabs and tools

- Repository tabs restored on restart, a welcome page with groups and worktrees, and a log of every git command.
- Submodules, worktrees, Git LFS, Git Flow, patches and archives, custom actions, and a Statistics page with an activity heatmap and the most changed files.
- Every keyboard shortcut listed in **Settings › Keyboard Shortcuts**, and a ⌘K palette for actions, branches and files.
- Repository settings as pages of the Settings window, with search; app icon colors that follow the macOS icon style.

---

## FAQ

### Is Cairn free?

Yes. Cairn is free and open source under the MIT license.

### Which Macs does it run on?

macOS 26 or later on Apple Silicon (M1 and newer). It uses the `git` already installed on your Mac.

### How is Cairn related to SourceGit?

Cairn is based on [SourceGit](https://github.com/sourcegit-org/sourcegit), rewritten from scratch in Swift and SwiftUI: no C# code is used. It runs the same git commands, so it behaves like SourceGit, and adds Mac features such as repository tabs, a ⌘K command palette and Recover Lost Work.

### Does Cairn work with GitHub, GitLab and Bitbucket?

Yes. Cairn clones, fetches, pulls and pushes over HTTPS or SSH with any Git host. Passwords and SSH passphrases are asked for in a Mac dialog.

### Can I undo a discard, reset or force push?

Yes. Before a command that throws work away, Cairn saves a copy you can restore for 7 days from **Recover Lost Work**.

### Does Cairn send anything about my repositories?

To show pictures of commit authors, Cairn asks Gravatar and Libravatar with a hash of the author's email address, and the repository's hosting service, which can get the address itself. Turn this off in **Settings › Appearance › Show pictures of authors**.

---

## Building

Requires **Xcode 26 or later** (Swift 6). There is no `.xcodeproj`: everything builds with Swift Package Manager.

```sh
./build.sh            # builds Cairn and installs it in ~/Applications
swift test            # unit tests
tools/grid-lint.sh    # spacing rules
tools/snap.sh         # light and dark snapshots of every page, in the background
tools/e2e-test.sh     # drives the installed app in the background
```

To open a repository from the terminal, install the `cairn` command from **Settings › Tools**, then run `cairn .`

`Sources/GitCore` runs git and parses its output. `Sources/CairnMac` is the app. Start with:

- [ARCHITECTURE.md](ARCHITECTURE.md): how the code fits together
- [docs/PORTING.md](docs/PORTING.md): how it maps to SourceGit, and what is ported
- [docs/STORIES.md](docs/STORIES.md): the backlog
- [design/DESIGN-SYSTEM.md](design/DESIGN-SYSTEM.md): colors, spacing and motion

---

## Contributing

Bug reports, ideas and pull requests are welcome:

- Branches and the checks to run: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security policy: [SECURITY.md](SECURITY.md)
- Found a bug? Use **Settings › Report a Bug**, which fills in a GitHub issue for you.

## License

MIT — see [LICENSE](LICENSE). Cairn is based on SourceGit, also MIT, and is not affiliated with its authors. The agent skills in `.agents/skills` come from [BAMA](https://github.com/daveebbelaar/bama) under their [own MIT license](.agents/skills/LICENSE).
