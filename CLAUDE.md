# SourceGit (SwiftUI)

Native macOS rewrite of SourceGit (C#/Avalonia). The C# reference app is at `../sourcegit`.

Before porting a feature, read @docs/PORTING.md: it maps C# folders to Swift ones, gives the reference version, build/test commands and what's ported.

Design rules: `design/DESIGN-SYSTEM.md`. Use its tokens; never raw colors, radii, or durations.

Build & verify: `./build.sh` (builds and installs `~/Applications/SourceGit.app`), `swift test`, `tools/grid-lint.sh`, `tools/snap.sh`, `swift tools/check-layout.swift /tmp/SourceGit-shots/*-layout.json`.
