# Fix log

## 2026-12-14 Conflict card off the 4 pt grid
Symptom: `working-copy-conflict` layout check failed: `conflictCard` started 99 pt into `conflictDetail`.
Cause: a content-sized card centered horizontally in a column whose width is not a multiple of 8 lands on odd points; M4 layout changes moved the column width.
Fix: the card spans the area width (`.frame(maxWidth: .infinity)`) and centers its own content.
Rule: Never grid-probe a content-sized view that is centered in a resizable column; probe a full-width container instead.
