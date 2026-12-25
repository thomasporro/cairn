# Cairn (SwiftUI)

Native macOS Git client (based on SourceGit C#/Avalonia at `../sourcegit`).

Before porting a feature, read @docs/PORTING.md: it maps C# folders to Swift ones, gives the reference version, build/test commands and what's ported.

Design rules: `design/DESIGN-SYSTEM.md`. Use its tokens; never raw colors, radii, or durations.

Build & verify, from this checkout's top folder. Always load `tools/isolated-env.sh` first, in every shell: without it, `./build.sh` replaces the user's `~/Applications/Cairn.app` and the tests run on whatever checkout was built last.

```sh
swift test && tools/grid-lint.sh
. tools/isolated-env.sh && ./build.sh
. tools/isolated-env.sh && tools/e2e-test.sh
. tools/isolated-env.sh && tools/snap.sh && swift tools/check-layout.swift "$CAIRN_SHOTS"/*-layout.json
```

Branches: start from `origin/develop` and open pull requests into `develop`, never `main` (it is the latest release). When users notice a change, add a line under "Unreleased" in `CHANGELOG.md`; for something still unreleased, edit its line instead. Details: `CONTRIBUTING.md`, `docs/RELEASING.md`.

Never interrupt the user while testing: `tools/snap.sh` and `tools/e2e-test.sh` run behind their windows without taking focus (`TestRun.swift`), so use those. Do not run `./build.sh --open`, `open` Cairn, or quit the user's running copy unless they ask. In app code call `TestRun.bringForward`, never `NSApp.activate()`.
