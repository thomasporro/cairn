# M7 Performance Report — Large-Repository Optimization

Benchmark target: [`pingdotgg/t3code`](https://github.com/pingdotgg/t3code) cloned read-only to `/tmp/t3code`:
- **63,908** commits across all refs
- **40,365** tree/blob entries at `HEAD` (**35,329** files)
- **7,364** branches (`7,363` parsed excluding `HEAD` symref)
- **1,220** tags

All timings and resident memory (RSS via `mach_task_basic_info`) were measured in **Release** mode (`RUN_BENCH=1 swift test -c release --filter benchmarkT3Code`) on Apple Silicon macOS.

## Before / After Summary

| Operation (`/tmp/t3code`, Release build) | Before | After | Delta / Speedup |
| --- | ---: | ---: | ---: |
| **Revision Files initial load (`HEAD`)** | 1,473.2 ms (40,365 nodes) | **16.2 ms** (46 root entries) | **90.9x faster** |
| **Revision Files RSS delta on load** | +36.9 MB (37.4 -> 74.3 MB) | **+1.2 MB** (37.5 -> 38.7 MB) | **-96.7% memory** |
| **Revision Files expand folder (`apps/server/src`, 121 entries)** | n/a (eager) | **12.9 ms** | On-demand |
| **Revision Files full `parseTree` (40,365 entries)** | 1,237.1 ms | **277.4 ms** | **4.5x faster** |
| **Revision Files lazy search (`"GitManager"`, 35,329 files)** | n/a | **121.8 ms** (57.0 ms list + 64.8 ms filter) | Loaded only when filtering |
| **`RepositorySnapshot.load` (2,000 commits, 7,363 branches, 1,220 tags)** | 1,529.4 ms | **906.1 ms** | **1.69x faster (-40.8%)** |
| **`BranchTree.build` (7,363 branches) on `@MainActor`** | 13.9 ms | **0.0 ms** (moved off `@MainActor`) | Eliminated main-thread stall |
| **`Log.parse` (2,000 commits)** | 11.1 ms | **3.2 ms** | **3.5x faster** |
| **`Log.parse` (19,000 commits)** | 109.6 ms | **31.8 ms** | **3.4x faster** |
| **`CommitGraph.generate` (2,000 / 19,000 commits)** | 0.6 ms / 12.5 ms | **0.6 ms / 13.1 ms** (off `@MainActor`, O(log P) row draw) | Non-blocking + faster scroll |
| **History RSS at 19,000 commits** | 110.4 MB | **101.1 MB** | **-9.3 MB** |
| **`TextDiff` (`GitManager.ts`, 5,175 lines)** | 20.2 ms | **17.2 ms cold / 0.004 ms cached** | **~4,300x faster on cache hit** |
| **`Blame` (`GitManager.ts`, 5,174 lines)** | 715.7 ms | **455.2 ms cold / 0.004 ms cached** | **~113,000x faster on cache hit** |
| **`CommitSearch` (`"perf"`, 1,000 results)** | 327.3 ms | **304.5 ms cold / 0.004 ms cached** | **~76,000x faster on cache hit** |

## What Changed

1. **Lazy per-folder Revision Files tree (`Sources/GitCore/RevisionFiles.swift`, `Sources/SourceGitMac/RevisionFilesView.swift`)**
   - Replaced eager `git ls-tree -r -t <rev>` with on-demand `git ls-tree <rev> [<path>/]` per expanded directory while preserving identical folder-first + numeric sort ordering.
   - Auto-expands only the ancestor directories of `selectedRevisionFile` when stepping between commits.
   - Added an inline file filter bar that lazily fetches `git ls-tree -r --name-only <rev>` once per revision off the main actor when searching.
   - Replaced O(n log n * pathLen) slash-count sorting in `parseTree` with linear depth bucketing (4.5x faster when full tree parsing is used).

2. **Commit parsing, graph layout, snapshot loading & paginated history (`Sources/GitCore/Models.swift`, `CommitGraph.swift`, `RepositorySnapshot.swift`, `BranchTree.swift`, `Sources/SourceGitMac/RepoModel.swift`, `HistoryView.swift`)**
   - Rewrote `Log.parse` to scan UTF-8 NUL delimiters directly without intermediate array allocations and fast-path empty ref decorations (~95% of commits).
   - Replaced O(ended * unsolved) `firstIndex` + `remove(at:)` in `CommitGraph.generate` with single-pass `isEnded` compaction and added `CommitGraph.firstPointIndex(in:minY:)` binary search so `CommitGraphRowCanvas` draws each visible row in O(active lanes * log P) instead of O(active lanes * P).
   - Moved `Log.parse`, `CommitGraph.generate`, `Branches.parse`, `BranchTree.build`, and `LocalChanges.parse` off `@MainActor` inside `RepositorySnapshot.load`; removed duplicate `InProgressCommand.detect` and redundant `loadLocalChanges()` on `openRepository`.
   - Added paginated commit loading (`Log.args(..., skip:)` + `RepositorySnapshot.loadMoreCommits` + auto-load near scroll bottom) and eliminated per-render `Array(commits.enumerated())` copying and O(N) HEAD lookups in `HistoryView`.

3. **Off-main-thread parsing, bounded LRU caching & process cancellation (`Sources/GitCore/LRUCache.swift`, `Git.swift`, `TextDiff.swift`, `Blame.swift`, `CommitSearch.swift`, `Sources/SourceGitMac/SyntaxHighlighter.swift`, `RevisionFilesView.swift`, `DiffView.swift`, `BlameSheet.swift`, `RepoModel.swift`)**
   - Added O(1) `BoundedLRU<Key, Value>` and `AsyncLRUCache<Key, Value>` actor.
   - Wired `ProcessBox` + `withTaskCancellationHandler` into `Git.runCapture` so cancelling a stale Swift `Task` immediately terminates the child `git` process.
   - Added bounded LRU caches for immutable `TextDiff` (64), pinned-revision `Blame` (32), `CommitSearch` (32, cleared on `reload()`), commit details/file lists (64), and highlighted `RevisionFilePreview` text (48).
   - Moved `SyntaxHighlighter.highlight` and `TextDiff.sideBySideRows()` off `@MainActor` so rapid commit/file stepping never stalls the UI thread.

## Reproducing

```bash
RUN_BENCH=1 swift test -c release --filter benchmarkT3Code
```
