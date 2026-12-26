# Contributing

## Branches

| Branch | Holds |
| --- | --- |
| `main` | The latest release, nothing else. Never the base of a pull request: it is only fast-forwarded, see [docs/RELEASING.md](docs/RELEASING.md) |
| `develop` | The next version. Default branch, the base of pull requests, and what nightly builds are made from |
| `feat/…`, `fix/…`, `chore/…`, `docs/…` | One change each, from `develop`, deleted after the merge |
| `hotfix/…` | An urgent fix for the released version, from `main`, when `develop` cannot be released |

1. Branch from `develop`. Every change goes through a pull request, the owner's and an agent's too: nothing is pushed to `develop` directly.
2. Open a pull request into `develop`. CI builds and tests it, on an Intel Mac. It is squashed into one commit, so the pull request title becomes the commit message: `feat: …`, `fix: …`, `chore: …`, `docs: …`.
3. Add a line under "Unreleased" in [CHANGELOG.md](CHANGELOG.md) when users notice the change, in words they would use. If it fixes or changes something that is still unreleased, edit that line instead of adding one.

If a release came out while your pull request was open, merge `develop` into it and check that your line is still under "Unreleased": git can put it in the released section without a conflict.

If CI cannot run because GitHub has no runner or a limit is reached, the owner may merge without it after `tools/grid-lint.sh`, `swift build` and `swift test` pass locally. `main`, releases and nightly builds still need a commit that passed CI, so run it again later.

Only `GitCore` has unit tests. When you change a decision in `CairnMac`, such as when to warn, ask or refresh, move it into `GitCore` and test it there.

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
