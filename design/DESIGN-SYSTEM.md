# Cairn Design System

Cairn keeps macOS's native look (`NavigationSplitView`, system toolbars, grouped `Form`, system scroll bars, and system dark mode). Tokens live in `Sources/CairnMac/UI/` and cover only what the system does not provide.

## Theme (`UI/Theme.swift`)
- `ThemeStore.defaultID` stays `"system"` so the app follows the Mac's accent color.
- Put `.themed()` on every scene root (`WindowGroup`, `Settings`).
- Use `.tint` or `Palette.accent` for accent fills, `Palette.accentText` for accent-colored text, and `Palette.onAccent` for text/symbols on an accent fill (never fixed white).
- Never hard-code hex colors in views. Define every custom color via `Color(light:dark:highContrastLight:highContrastDark:)`.

## Grid (`UI/Grid.swift`)
- Every padding, spacing, and metric uses `Space` (`xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 20`, `xxl 24`, `section 32`, `margin 20`). Raw numbers are limited to `0`, `1`, `2`, or multiples of `4`.
- Window and sheet margins are `Space.margin` (`20`); related controls sit `Space.sm` (`8`) apart; groups `Space.lg`–`Space.xl`.
- Mark custom pages, panels, and sheets with `.gridArea` and their main parts with `.gridProbe` so `tools/check-layout.swift` validates alignment in snapshot mode.

## Surfaces & Semantic Colors (`UI/Surfaces.swift`)
- `Surface.editor` for code wells, diffs, and text editors; `Surface.hairline` for subtle 1 pt borders. `Surface.titleBar` sits behind the toolbar and repository tabs so pane dividers stop below them.
- `NightSky` (`Surface.nightSky`, `Surface.nightSkyHorizon`) is the starry sky behind the toolbar of the main window, only in nightly builds: night in dark mode, dawn in light mode. It fades into the page. `tools/make_icon_nightly.py` puts the same sky in the app icon, above the chosen icon color.
- `Surface.countFill` for translucent neutral count capsules; `Surface.refFill` for accent-tinted branch/tag pills; `Surface.headRowFill` and `Surface.headRowBorder` for the warm wash and hairline frame on the current HEAD commit row.
- `Surface.warningFill` and `Surface.errorFill` for inline banners (conflicts, git errors, push rejections).
- `Surface.conflictMineFill` and `Surface.conflictTheirsFill` for the two sides in the conflict editor. Never green or red: neither side is an addition or a deletion.
- `Surface.diffAddedFill`, `Surface.diffDeletedFill`, `Surface.diffIndicatorFill`, `Surface.diffEmptyFill` for diff rows.
- `SemanticColor` (`added`, `deleted`, `modified`, `renamed`, `untracked`, `warning`, `error`) for git status badges, diff gutters, and alerts. Always pair color with a letter badge, icon, or word — never color alone.
- `RefBadgePalette` (`headFill`, `headForeground`, `localTint`, `remoteTint`, `tagTint`, `stashTint`) for compact, type-coded ref badges (`RefBadgeView`) with 1 pt borders and leading SF Symbols.
- `AvatarPalette` provides 8 deterministic four-mode colors for author monogram avatars (`AuthorAvatarView`).
- `GraphPalette` provides 10 four-mode lane colors for the commit graph.

## Radius (`UI/Radius.swift`)
- `Radius.badge` (`4`) for compact 16×16 status badges.
- `Radius.xs` (`6`) for text editors, code wells, and inline banners.
- `Radius.sm` (`8`) for controls and sidebar row highlights.
- `Radius.row` (`10`) for row hover fills; `Radius.md` (`12`) for cards and previews; `Radius.lg` (`18`) for widgets; `Radius.xl` (`26`) for floating glass panels.
- Nested corners stay concentric: `inner = outer - inset`.

## Layout (`UI/Layout.swift`)
- Shared split-column widths (`sidebarMin/Ideal`, `localChangesMin/Ideal`, `historyMin/Ideal`), table column widths, diff gutter/line-number sizing, and sheet widths (`compactSheetWidth 360`, `sheetWidth 480`, `wideSheetWidth 640`).
- Controls take their height from `.controlSize`, never fixed heights.

## Zoom (`UI/Zoom.swift`)
View > Zoom In / Zoom Out / Actual Size (⌘= ⌘- ⌘0) scales text and layout from 80 % to 150 %, saved as `AppPreferences.uiZoom`.
- Text styles go through `.font(.scaled(.caption))`, never `.font(.caption)`: macOS ignores `dynamicTypeSize`, so the system styles never grow. Chain as usual: `.scaled(.callout).weight(.semibold)`, `.scaled(.body, design: .monospaced)`.
- `Space`, `Radius` and `Layout` tokens already follow the zoom. A size without a token is `Zoom.pt(240)`, never a bare number; a fixed point size in a font is `.system(size: Zoom.pt(16))`.
- Put `.zoomedListRows()` on the content inside every `List` (`sidebar: true` for a sidebar-style List): a List ignores a font set above it, and keeps a label's title at a fixed x, so a zoomed icon would run into it.
- Buttons: `.zoomedButtonStyle(.glassProminent)` (or `.glass`, `.bordered`, `.borderedProminent`, `.borderless`), never `.buttonStyle(...)` with those: system buttons ignore a `.font` on the button and only grow with a font on their label, which the style adds. Unstyled buttons get it from the window root. Keep `.controlSize(.small)` as it is.
- A `Link` in a view needs `.buttonStyle(.link)`, or the root button style draws it as a bordered button.
- `.controlSize(Zoom.controlSize(.small))` only on what has no label to scale: `ProgressView`, `.toggleStyle(.button)`, `.toggleStyle(.switch)` outside a Form.
- Native controls ignore fonts, and `scaleEffect` blurs text AppKit draws. Pop-up pickers: `.zoomedPopup()` (drawn in a scaled AppKit view, sharp). Segmented pickers, switches and checkboxes without a title: `.zoomDrawn()`. Checkboxes with a title: nothing, the title follows the root font. Put either right after the control and its own modifiers (`.fixedSize()`, `.settingsItem(…)`).
- In a Form, a pop-up or switch row is `.zoomedFormPicker(title)` / `.zoomedFormSwitch(title)`: the title stays text, only the control is scaled.
- Toolbar controls get `.toolbarSystemSize()`: the toolbar and window title stay at system size at every zoom, as in Safari and Mail. Zoom scales content, not window chrome.
- A `Menu` label is `ZoomedControlLabel(title:systemImage:)`: a menu only takes a font set on the text inside it.
- `ContentUnavailableView` gets `.zoomedEmptyState()`.
- Form section headers get `.zoomedSectionHeader()`, and footers without a font `.zoomedSectionFooter()`: the Form styles them only while no font is set. Write `Section { … } header: { Text("…").zoomedSectionHeader() }`, not `Section("…")`.
- At 100 % the zoom must change nothing: no `controlSize` or other environment value at the root (Form switches size themselves only while it is unset). Check with a base-vs-branch snapshot diff, not by eye.
- The window, the History and detail panes, and the blame and conflict sheets keep their minimum sizes, so 150 % still fits a laptop screen. The grid checks (`tools/grid-lint.sh`, `check-layout.swift`) hold at 100 % only.

## File Panes (`UI/FilePaneKit.swift`)
Every page with a file list beside a diff or preview is built from these, so the pages look and measure the same.
- `.paneHeader()` for the bar at the top of a pane: `Layout.paneHeaderHeight` (`32`) with a divider below. Use it on both sides of a split so the dividers meet.
- `PaneFieldWell` around a filter field in a pane header, with `ClearFilterButton` at its end.
- `FileTitleLabel` for a file in a list or header: name first, folder in gray, middle truncation and the full path in the tooltip. Never show a bare full path.
- `FileStatusBadge` for the status letter. It turns white on the accent selection; `FolderTreeRow` for folders, and `FileChangeTree.fileIndent` to indent files under them.
- `.background(SplitPaneWidth(name:ideal:))` on the list in an `HSplitView`, so it starts at its ideal width. Put the other pane in one container: a split lays itself out again when its child is replaced.
- Empty panes use `ContentUnavailableView`; list rows have no separators.

## Sheets (`UI/SheetKit.swift`)
- Every form sheet is a `SheetShell` with `SheetSection` cards of `SheetRow` and `SheetToggleRow`. They set the margins, the row height and the edges: add no padding of your own around them.
- Text fields are `Layout.sheetFieldWidth` (`240`) wide. A field with a Choose… button shares that width.
- Pop-ups use `.sheetPopup()`, never `.fixedSize()`: a pop-up is as wide as its longest item, so one long branch or account name would push the sheet out of its margins.
- `SheetHeader` draws the icon with `SheetIconBadge`, a solid fill. Pick a plain symbol, not a `.circle` one, which puts a circle in the circle.

## Window Behavior (`UI/WindowBehavior.swift`)
- Put `.noInitialFocus()` on windows and sheets so they open calm with no unasked-for focus ring or cursor (except typing-only panels like `AskpassRunner`).

## Appearance Settings (`UI/AppearanceSettings.swift`)
- `AppearanceSettings` exposes the accent picker in Settings > Appearance (`Command-,`). Light and dark mode follow macOS.
- Use `APP_ACCENT=<id>` to compare accents in snapshot mode.

## General Rules
- One primary (`.borderedProminent`) button per page or sheet.
- Glass buttons beside the primary one (Cancel, Clear, Skip) use `.secondaryGlass`, never `.glass`, which takes the workspace color.
- Style custom controls with `ButtonStyle` / `ToggleStyle`, never raw shapes.
- Icon buttons and toggles in dense content headers (commit detail, diff, file preview) use `.quietIcon`; `QuietOverflowMenu` is their `…` menu and `CopyButton` their copy button. "On" is a neutral fill, never the accent, so the diff keeps the strongest color. Switching between tabs of a pane uses a segmented `Picker`.
- Commit, branch and tag menus give an icon only to a branch or tag and to Checkout (`checkmark.circle`), Pull (`arrow.down.to.line`), Push (`arrow.up.to.line`), Merge (`arrow.triangle.merge`), Copy (`doc.on.doc`) and Delete (`trash`). The current branch has a checkmark. macOS 27 hides menu icons without `.showsMenuIcons()`. Other actions stay text, made with `Button(plain:)` so that all text starts on one edge: an icon on every item helps nobody find one.
- Never animate a view's first layout, search results, or switchers. Respect Reduce Motion.
- A link has the accent text color, an underline and the hand pointer: `.linkLook()` on a `Link` or button, `LinkedText` for links inside a selectable text. A selectable `Text` shows the text cursor over its links.
- Truncate long paths in the middle with full path in `.help(...)`.
