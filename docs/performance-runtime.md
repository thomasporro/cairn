# Runtime performance pass (2026-12-19)

Goal: a faster app on a large repository without changing what SourceGit does. Every change was measured
before and after on the release build, through the UI (debug bridge), not only through GitCore.

## Setup

- Repository: [`pingdotgg/t3code`](https://github.com/pingdotgg/t3code) at `f887baaea9`, cloned to `/tmp/t3code`:
  67,498 commits, 8,040 branches, 1,245 tags, 40,926 files.
- Local Changes: a shared clone of it with 3,000 changed files and 500 new ones.
- Tab switching: t3code, that clone and `../sourcegit`.
- Apple M4 Pro, macOS 27.3, release builds, 3 runs each, medians.
- Baseline: `develop` at `5b8cf74` plus the probe commits only.

Reproduce:

```bash
git clone https://github.com/pingdotgg/t3code /tmp/t3code
CAIRN_APP_BIN=<Cairn binary> tools/bench-ui.sh 3 results.json   # UI, runs behind your windows
RUN_BENCH=1 swift test -c release --filter benchmarkT3Code         # GitCore
```

`tools/bench-ui.sh` drives a Cairn copy through the debug bridge (`bench` command, `DebugBridge+Bench.swift`).
"Stall" is the longest time the main thread did not answer (`PerfProbe`: a background thread pings it every 5 ms).
Times end when the main thread is idle again, so they include drawing.

## Results

| What the user does (t3code) | Before | After | Change |
| --- | ---: | ---: | ---: |
| Open the repository: History on screen | 717 ms | **597 ms** | −17 % |
| Open the repository with 3,500 changes: History on screen | 1,145 ms | **456 ms** | −60 % |
| Open it: Local Changes counted | 1,145 ms | 946 ms | −17 % |
| Open it: longest main-thread stall | 231 ms | 199 ms | −14 % |
| Local Changes page and Stage All / Unstage All: longest stall | 453 ms | **153 ms** | −66 % |
| Switch tab: average / slowest | 24 / 179 ms | **11 / 45 ms** | −53 % / −75 % |
| Switch tab: longest stall | 507 ms | **254 ms** | −50 % |
| Memory after the whole run | 325 MB | **275 MB** | −15 % |
| Step to the next commit (Down arrow) | 113 ms | 118 ms | same (git-bound) |
| Scroll History, per frame (avg / p95) | 8.4 / 10.6 ms | 8.3 / 10.6 ms | same |
| Commit search ("fix") | 361 ms | 385 ms | same (git-bound, noisy) |
| Launch to first window | 243 ms | 259 ms | same |
| CPU while idle, 10 s | 50 ms | 43 ms | same |

Search and stepping were also compared alone, several times: equal within noise
(first search stall ~100 ms in both; stepping 111–123 ms against 114–132 ms).

GitCore, same run: `RepositorySnapshot.load` 479 ms with `git status`, 378 ms without — what History now waits for.

## What changed

1. **Context menus are built when they open** (`HistoryView`, `SidebarRows`, `LocalChangesView`). SwiftUI built every
   row's menu with the row: a disk check and a URL per changed file, a pass over all 8,040 branches per sidebar row,
   a checkout lookup per History row. The menus are now views of their own. Their items are unchanged: compared with
   the baseline by opening each menu through the bridge (`context_menu` probe; index is offset in points * 100 + list).
2. **Local Changes rows are cheap to count.** A row sits in a one-view container, so `List` knows each file is one
   row without building its gestures and menu. The tree of each list is kept until its files change.
3. **History does not wait for `git status`.** `reload()` loads Local Changes beside the rest, as SourceGit refreshes
   commits and working copy changes on their own, and still returns once both are in. Same git commands and arguments.
4. **Big diff stats are parsed off the main thread** (over 64 KB). Small ones stay on it: leaving it made the detail
   pane render twice per step.

## Checked

- `swift test`: 394 tests pass. `tools/grid-lint.sh` passes. `tools/e2e-test.sh`: 41 checks pass.
- `tools/snap.sh` on both builds: 210 screenshots each; the layouts match except the History/detail split position.
- Self-checks failing in both builds, before and after: `diff-all-lines keeps its place` and the stash conflict UI
  flow (3 of 5 checks fail on the baseline when run alone, at random).

## Not changed

- `git log`, `git status` and `git rev-list` cost most of opening t3code (400, 680 and 320 ms). Their arguments are
  SourceGit's.
- What is left of a tab switch and of the Local Changes stall is SwiftUI itself: rebuilding the window's views and
  diffing a 3,500-row `List`. Going further means AppKit tables.
- History keeps the rows it has scrolled past (`LazyVStack`), about 80 MB after 1,200 rows; `List` would recycle them
  but changes how History draws and selects.
