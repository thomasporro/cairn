# Contributing

## Branches

| Branch | Holds |
| --- | --- |
| `main` | What has been released. Moves only for a release or an urgent fix |
| `develop` | The next version. Default branch, and the base of pull requests |
| `feat/…`, `fix/…`, `chore/…`, `docs/…` | One change each, from `develop`, deleted after the merge |
| `hotfix/…` | An urgent fix for the released version, from `main` |

1. Branch from `develop`.
2. Open a pull request into `develop`. CI builds and tests it. It is squashed into one commit, so the pull request title becomes the commit message: `feat: …`, `fix: …`, `chore: …`, `docs: …`.
3. Add a line under "Unreleased" in [CHANGELOG.md](CHANGELOG.md) when users notice the change.

A hotfix is merged into `main`, then `main` is merged back into `develop`.

## Before you push

```sh
swift test
tools/grid-lint.sh
./build.sh && tools/snap.sh     # UI changes: look at /tmp/Cairn-shots
tools/e2e-test.sh
```

`./build.sh` replaces `~/Applications/Cairn.app`. To keep your own copy, or to work in two checkouts at once, set `CAIRN_APP_DIR`, `CAIRN_SCRATCH`, `CAIRN_SHOTS` and `CAIRN_APP_BIN` (see the top of `build.sh` and `tools/snap.sh`).

Builds are signed ad hoc. If macOS asks again and again for access to the keychain, name a certificate of yours: `git config cairn.signIdentity "Apple Development: …"`.

Where things are: [ARCHITECTURE.md](ARCHITECTURE.md). How features map to SourceGit: [docs/PORTING.md](docs/PORTING.md). Releases: [docs/RELEASING.md](docs/RELEASING.md).
