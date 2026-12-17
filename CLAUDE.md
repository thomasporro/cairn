# Cairn (SwiftUI)

Native macOS Git client (originally ported from SourceGit C#/Avalonia at `../sourcegit`).

Before porting a feature, read @docs/PORTING.md: it maps C# folders to Swift ones, gives the reference version, build/test commands and what's ported.

Design rules: `design/DESIGN-SYSTEM.md`. Use its tokens; never raw colors, radii, or durations.

Build & verify: `./build.sh` (builds and installs `~/Applications/Cairn.app`), `swift test`, `tools/grid-lint.sh`, `tools/snap.sh`, `swift tools/check-layout.swift /tmp/Cairn-shots/*-layout.json`.

Never interrupt the user while testing: `tools/snap.sh` and `tools/e2e-test.sh` run behind their windows without taking focus (`TestRun.swift`), so use those. Do not run `./build.sh --open`, `open` Cairn, or quit the user's running copy unless they ask. In app code call `TestRun.bringForward`, never `NSApp.activate()`.
