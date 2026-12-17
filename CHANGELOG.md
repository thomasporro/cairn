# Changelog

What changed for people who use Cairn. Versions follow [Semantic Versioning](https://semver.org); before 1.0, any version may change how things work.

## Unreleased

### Added

- Settings > About, with the version, links and updates
- Settings > Report a Bug, which fills in a GitHub issue for you
- Update check and installation inside the app
- `+N` on commits with many branches and tags, with a list you can filter

### Fixed

- Focus on Current Branch showed only commits that carry a branch or tag
- Fetching from all remotes ignored the SSH key of each remote
- Commit and Push with nothing staged did not push; it can now also make an empty commit or stage only the selected files
- Discard All left the folder of a moved submodule behind
