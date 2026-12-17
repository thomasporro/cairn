# Changelog

What changed for people who use Cairn. Versions follow [Semantic Versioning](https://semver.org); before 1.0, any version may change how things work.

## Unreleased

### Added

- Settings > About, with the version, links and updates
- Settings > Report a Bug, which fills in a GitHub issue for you
- Update check and installation inside the app
- `+N` on commits with many branches and tags, with a list you can filter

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
