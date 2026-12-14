# Fix log

## 2026-12-14 Conflict card off the 4 pt grid
Symptom: `working-copy-conflict` layout check failed: `conflictCard` started 99 pt into `conflictDetail`.
Cause: a content-sized card centered horizontally in a column whose width is not a multiple of 8 lands on odd points; M4 layout changes moved the column width.
Fix: the card spans the area width (`.frame(maxWidth: .infinity)`) and centers its own content.
Rule: Never grid-probe a content-sized view that is centered in a resizable column; probe a full-width container instead.

## 2026-12-14 History columns shifted on a repo with long branch names
Symptom: opening github.com/pingdotgg/t3code (7,286 branches, CI refs like `origin/factory/pr-55759-a1797257746`) misaligned Author/Date/SHA per row; ref capsules overflowed left over the graph.
Cause: ref capsules used `.fixedSize(horizontal: true)`, so graph + refs could be wider than the Subject column and the row HStack shifted the fixed-width columns.
Fix: refs truncate in the middle (with a tooltip) and the Subject column clips (`minWidth: 0` + `.clipped()`).
Rule: Never `fixedSize` user-provided text inside a column of a table-like row. Check big real repos with `APP_SNAPSHOT_REPO=<path> APP_SNAPSHOT_PAGES=real-repo tools/snap.sh`.
