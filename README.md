# Cairn

A native Git client for macOS, written in Swift and SwiftUI. It started as a port of [SourceGit](https://github.com/sourcegit-org/sourcegit), and runs the `git` you already have installed.

> **Early version (0.1).** Local work is well tested. Remotes that need a login, hosting accounts, Git LFS servers and signed commits have had little real-world use, so try those on a repository you can afford to lose first.

## Features

- **History:** commit graph, search, filters, blame, file history, and comparing any two revisions
- **Changes:** stage files or single hunks, amend, stash, discard, resolve conflicts
- **Diffs:** unified or side by side, find in diff, image comparison
- **Branches:** merge, rebase, interactive rebase, cherry-pick, revert, reset, bisect, reflog
- **Remotes:** clone, fetch, pull, and push with lease
- **Also:** submodules, worktrees, Git LFS, Git Flow, patches, statistics, custom actions
- **Around the app:** repository tabs, a command palette (⌘K), a log of every git command, and a `cairn` command for the terminal

## Requirements

- macOS 26 or later
- Xcode 26 or later, to build it
- Git

## Build

There is no download yet. To build Cairn and install it in `~/Applications`:

```sh
./build.sh --open
```

To open a repository from the terminal, install the `cairn` command from Settings > General, then run `cairn .`

## Develop

```sh
swift test            # unit tests
tools/grid-lint.sh    # spacing rules
tools/e2e-test.sh     # drives the installed app; keep it in front while it runs
```

`Sources/GitCore` runs git and parses its output. `Sources/CairnMac` is the app. Start with:

- [ARCHITECTURE.md](ARCHITECTURE.md): how the code fits together
- [docs/PORTING.md](docs/PORTING.md): how it maps to SourceGit, and what is ported
- [docs/STORIES.md](docs/STORIES.md): the backlog
- [design/DESIGN-SYSTEM.md](design/DESIGN-SYSTEM.md): colors, spacing and motion

## License

[MIT](LICENSE). Cairn is based on SourceGit, also MIT, and is not affiliated with its authors. The agent skills in `.agents/skills` come from [BAMA](https://github.com/daveebbelaar/bama) under their [own MIT license](.agents/skills/LICENSE).
