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

# Launch pass (2026-12-20)

Same machine, repository and method. Release builds of `develop` at `77f0e98` (before) and this branch (after),
3 runs each, medians. New probes: `bench type:<text>` / `set:<text>` type into the focused field of a sheet,
`bench palette_blame` opens ⌘K's Blame list; the GitCore bench (`RUN_BENCH=1`) now also times the palette,
Statistics, File History and, with `BENCH_DIRTY=<clone with changes>`, Recover Lost Work copies.

## Regression check

`tools/bench-ui.sh` on `develop` matches the 2026-12-19 numbers except tab switching (35 / 265 ms against 11 / 45 ms).
The 2026-12-19 baseline build (`b835e88`) measures the same today (44 / 226 ms), so that is the machine, not the code.

## Results

| What the user does (t3code) | Before | After |
| --- | ---: | ---: |
| ⌘K: type the first letter | 128 ms | **63 ms** |
| ⌘K: type the next letters ("gi", "git") | 71 / 55 ms | **30 / 15 ms** |
| ⌘K Blame list: type the first letter | 116 ms | **29 ms** |
| Statistics page: longest stall while it loads | 221 ms | **146 ms** |
| Statistics page: clicking an author, changing the period | ~300 ms on the main thread | off the main thread |
| Recover Lost Work: first copy before Reset --hard, 3,000 changed files | 5.4 s (over the 5 s limit: asks) | **3.1 s** |

## What changed

1. **⌘K ranks files off the main thread.** 40,926 paths took ~75 ms per keystroke. Results are kept with the query
   they belong to; Enter ranks synchronously when they are behind, so it never opens a file from the last query.
2. **The Statistics page computes off the main thread.** Its body built `StatisticsDetail` (143 ms) and the author
   card (133 ms) on every redraw, including every refresh of the repository while the page is open. They now run in
   a task keyed by the commits, period and author. `StatisticsDetail.author` counts the period's commits instead of
   building a second full detail (133 ms → 1 ms).
3. **Recover Lost Work writes the files ahead.** When Local Changes lists 500 or more changes (at most every
   5 minutes), `RecoveryStore.prepare` writes the files into the store in the background (3.8 s on that clone), so the
   copy before Reset --hard or Discard All only writes what changed since. A copy cancels a `prepare` still running.

## Bugs found while testing

- **Cancel Reapply could leave a “Drop Stash” banner.** A reload already looking for the stash when Cancel Reapply
  ran wrote its record back afterwards. A stash found is now dropped when the latest status has no conflicts.
- The stash conflict self-check waited a fixed 0.5–0.8 s for git; it now waits for the state (up to 5 s).
  It passed 5 of 5 runs; it failed at random before.
- `open_sheet statistics` on the debug bridge failed since Statistics became a page (S-110); `tools/e2e-test.sh`
  now checks the page. 67 checks pass.

## Not changed

- ⌘K's first letter is still 63 ms on t3code: SwiftUI lays out all 8,040 branches of the Checkout section.
  Capping that section would change what the palette lists.
- **Recover Lost Work on a very dirty repository, right after opening it.** Until `prepare` is done, the first copy
  of 3,000 changed files still takes ~5.4 s and asks whether to go on without a copy. Every copy also packs all its
  changed files again (~1.5 s); packing only what is new (`pack-objects --incremental`) could skip objects that only
  a pack in the repository holds, which its gc may delete.
- **Recover Lost Work makes the actions it protects slower** (Settings says so under the switch). The copy runs
  before Discard, Reset --hard, Delete Branch and the rest, and the action waits for it:

  | Repository | Changes | Before Reset --hard | Before Delete Branch |
  | --- | --- | ---: | ---: |
  | t3code (40k files) | 5 edited, 2 new | 1.06–1.22 s | 0.28–0.41 s |
  | 1-file repository | 1 edited, 1 new | 0.21–0.46 s | 0.03–0.11 s |
  | t3code | 3,000 edited | 3.1 s (5.4 s before `prepare` is done) | |

  Most of the ~1 s on t3code is git going through all 40k files to find the few that changed.
- Blame (615 ms) and File History (345 ms) of `GitManager.ts` are git itself, off the main thread.

## Checked

`swift test`: 413 pass. `tools/e2e-test.sh`: 67 pass. `tools/grid-lint.sh` passes. `tools/snap.sh`: 222 screenshots,
layouts pass, every self-check passes (the stash conflict page run 5 more times after its fix).

# Long-use pass (2026-12-21)

Cairn felt slower over a day of use. Same machine and repository. `tools/bench-ui.sh` on `develop` at `1949229`
(4 runs) and on this branch (3 runs), interleaved, medians. New: `tools/bench-soak.sh` (about a minute), for what
the UI benchmark does not see: files and refs changing in the tab on screen and in one behind it, and a History
scrolled down to 20,000 commits. One run each.

## The regression

`develop` had become slower than the 2026-12-19 build (`b835e88`), measured the same evening: twice the stalls and
90 MB more. Since the separate Welcome window (`c813363`), both windows hosted the whole page, and SwiftUI keeps a
hidden window up to date. A repository opened from the Welcome window was drawn, loaded and fetched twice.

## Results

| What the user does (t3code) | Before | After |
| --- | ---: | ---: |
| Open the repository: longest stall | 430 ms | **273 ms** |
| Switch tab: longest stall | 575 ms | **355 ms** |
| Step to the next commit | 165 ms | **131 ms** |
| Local Changes and History pages: longest stall when switching | 430 / 283 ms | **226 / 150 ms** |
| Memory after the whole run | 367 MB | **278 MB** |
| Refresh with 20,000 commits loaded | 2,033 ms | **527 ms** |
| The same: longest stall | 1,715 ms | **51 ms** |
| Refs move in the tab on screen: longest stall | 273 ms | **32 ms** |
| Four ref changes in a tab behind: git processes | 44 | **1** |

Unchanged within noise: scrolling, search, Stage All and Unstage All, opening Local Changes (about 700 ms).

## What changed

1. **Only the window on screen has a page** (`LauncherView.isShown`).
2. **`CommitGraph` and `CommitRefResolver` are classes.** Every History row holds both. SwiftUI compared their arrays
   element by element, for each row, after each refresh; now it compares one pointer.
3. **Refreshes after file events run one at a time, and wait behind another tab** (`refreshAfterFileEvents`).
   Only the change count of such a tab shows, so it is refreshed at most every 10 s. Its History catches up when the
   tab comes back.
4. `git status` output is parsed off the main thread.

## Not changed

- Stage All of 3,000 files (3.3 s the first time) is git writing 3,000 objects.
- `diff-all-lines keeps its place` fails in `tools/snap.sh` on both builds.

# Tab switching pass (2026-12-22)

Each of the last 5 tabs keeps the pane beside its sidebar (`RecentPanes`), so going back to one does not build it
again. Three tabs, longest stall of a switch, medians of three interleaved runs:

| Switch to (3 tabs open) | Before | After |
| --- | ---: | ---: |
| Local Changes, 3,000 files | 270 ms | **129 ms** |
| History, second repository | 199 ms | **98 ms** |
| History, 67k commits | 125 ms | **98 ms** |
| Worst switch in `tools/bench-ui.sh` | 313 ms | **174 ms** |
| Memory at the end of that run | 259 MB | 307 MB |

- A pane behind is taken out of the window. Hidden with SwiftUI, its ⌘↩ would still commit, in the wrong repository.
- Keeping the sidebar as well saved 5 to 40 ms more. Left out: it needs its own sidebar style and safe area.
- Memory grows by about 14 MB each time a tab is opened and closed, with or without this change, then levels off
  (450 to 550 MB over 40 rounds) and falls again. It is CoreGraphics' cache of drawn letters, not a leak: `leaks`
  finds none, and closed tabs are freed.
- Selecting the first commit of a repository can move the divider under History. It did before this change too.

# Scrolling pass (2026-12-22)

A History row draws its graph, avatar, author, SHA and date in one `Canvas` instead of a view for each. Those columns
were over half the cost of a new row. Main-thread CPU per frame on a large repository, two interleaved runs (each the
median of three scrolls); a frame has 8.3 ms at 120 Hz:

| Scroll speed | Before | After | Frames over 8.3 ms |
| --- | ---: | ---: | ---: |
| 30 pt per frame | 4.5 ms | **3.4 ms** | 0 → 0 of 500 |
| 120 pt per frame | 8.3 ms | **6.3 ms** | 160 → 4 of 300 |
| 400 pt per frame (hard flick) | 22.4 ms | **15.4 ms** | 110 → 78 of 110 |

- Measured with the debug bridge's `scroll_frames:<points per frame>` bench. The older `scroll_history` always shows
  about one display frame (8.3 ms), so it cannot tell a fast row from a slow one.
- Hard flicks still drop frames: SwiftUI builds every row from scratch, and one with only text costs about 5 ms per
  frame at that speed. Going further needs an AppKit table that reuses its rows.
- Not measured: diffs, file lists and the sidebar.
