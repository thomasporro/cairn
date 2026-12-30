import AppKit
import GitCore
import SwiftUI

/// Steps the file list beside a diff from the diff's own header.
struct DiffFileNavigation {
    let canGoBack: Bool
    let canGoForward: Bool
    let step: (Int) -> Void
}

/// Rows on screen. A class, so scrolling never re-renders the diff.
@MainActor
final class DiffViewport {
    /// The one shown last, for self-checks.
    private(set) static weak var latest: DiffViewport?

    var visibleRows: ClosedRange<Int>?
    var rows: [DiffRowKey] = [] {
        didSet { Self.latest = self }
    }

    func update(_ ids: [Int]) {
        guard let first = ids.min(), let last = ids.max() else { return }
        visibleRows = first...last
    }
}

/// Find matches for the current query. The body reads them several times per render, and scanning a
/// 5,000-line diff takes 10 ms each time.
@MainActor
private final class DiffMatchCache {
    struct Key: Equatable {
        let diffToken: Int
        let sideBySide: Bool
        let query: String
        let caseSensitive: Bool
    }

    private var key: Key?
    private var indices: [Int] = []

    func indices(for key: Key, compute: () -> [Int]) -> [Int] {
        if key != self.key {
            indices = compute()
            self.key = key
        }
        return indices
    }
}

/// A jump to the `@@` row of a hunk. `token` makes repeated jumps to one hunk scroll again.
struct HunkJump: Equatable {
    let position: Int
    let row: Int
    let token: Int
}

struct DiffView: View {
    let target: DiffTarget?
    let repoURL: URL?
    @Binding var sideBySide: Bool
    var findModel: RepoModel? = nil
    var onWorkingCopyChanged: (() -> Void)? = nil
    var fileNavigation: DiffFileNavigation? = nil
    /// Several files are selected, so there is no single diff to show.
    var selectedFileCount = 0
    var comments: ((TextDiff) -> DiffLineComments)?

    @State private var result: DiffResult?
    @State private var loadedKey: String?
    @State private var sideBySideRows: [SideBySideRow] = []
    @State private var highlightedLines: [Int: AttributedString] = [:]
    @State private var showLoading = false
    @State private var showWhitespaceChanges = true
    @State private var allowLarge = false
    @State private var selectedLineIndices: Set<Int> = []
    @State private var lastClickedIndex: Int?
    @State private var isApplyingPatch = false
    @State private var patchError: String?
    /// Lines waiting for the user to confirm a discard, with the dialog's title.
    @State private var pendingDiscard: (lines: Set<Int>, title: String)?
    @State private var reloadNonce = 0
    @State private var localIsFinding = false
    @State private var localFindQuery = ""
    @State private var localFindCaseSensitive = false
    @State private var currentMatchCursor = 0
    @State private var hunkJump: HunkJump?
    /// The comment last jumped to, counted from the top.
    @State private var commentJump: Int?
    /// Scrolls without marking a hunk: to keep the place when the number of lines changes.
    @State private var place: HunkJump?
    @State private var contextLines = DiffContext.minimum
    @State private var loadedContextLines = DiffContext.minimum
    @State private var showsContextOptions = false
    @State private var viewport = DiffViewport()
    @State private var matchCache = DiffMatchCache()
    /// Goes up with every diff shown, so cached matches never belong to an older one.
    @State private var diffToken = 0
    @FocusState private var findFieldFocused: Bool

    private var isFinding: Bool {
        get { findModel?.isFindingInDiff ?? localIsFinding }
    }

    private var findQueryBinding: Binding<String> {
        if let findModel {
            return Binding(
                get: { findModel.diffFindQuery },
                set: { findModel.diffFindQuery = $0 }
            )
        }
        return $localFindQuery
    }

    private var findCaseSensitiveBinding: Binding<Bool> {
        if let findModel {
            return Binding(
                get: { findModel.diffFindCaseSensitive },
                set: { findModel.diffFindCaseSensitive = $0 }
            )
        }
        return $localFindCaseSensitive
    }

    private var activeFindQuery: String {
        findModel?.diffFindQuery ?? localFindQuery
    }

    private var activeFindCaseSensitive: Bool {
        findModel?.diffFindCaseSensitive ?? localFindCaseSensitive
    }

    private var matchIndices: [Int] {
        guard isFinding, !activeFindQuery.isEmpty, let textDiff = result?.textDiff else { return [] }
        let key = DiffMatchCache.Key(
            diffToken: diffToken,
            sideBySide: sideBySide,
            query: activeFindQuery,
            caseSensitive: activeFindCaseSensitive
        )
        return matchCache.indices(for: key) {
            sideBySide
                ? DiffSearch.matchingSideBySideRowIndices(in: sideBySideRows, query: key.query, caseSensitive: key.caseSensitive)
                : DiffSearch.matchingLineIndices(in: textDiff, query: key.query, caseSensitive: key.caseSensitive)
        }
    }

    private var activeMatchIndex: Int? {
        let matches = matchIndices
        guard !matches.isEmpty else { return nil }
        return matches[currentMatchCursor % matches.count]
    }

    private var localPatchContext: (change: LocalChange, isStaged: Bool)? {
        guard case .local(let change, let isStaged) = target,
              !change.isConflicted,
              !(change.workTree == .untracked && !isStaged) else {
            return nil
        }
        return (change, isStaged)
    }

    private var shownContextLines: Int {
        AppSettings.shared.value.showsAllDiffLines ? DiffContext.allLines : contextLines
    }

    /// The number of lines is not part of `contentKey`, so the diff stays on screen while it changes.
    private var loadKey: String {
        guard case .local = target else { return "\(contentKey)|\(shownContextLines)" }
        return "\(contentKey)|\(shownContextLines)|\(findModel?.localChangesRevision ?? 0)"
    }

    private var contentKey: String {
        let targetKey: String
        switch target {
        case .local(let change, let isStaged):
            targetKey = "local|\(isStaged)|\(change.path)|\(change.index.rawValue)|\(change.workTree.rawValue)|\(change.amendParent ?? "")"
        case .commit(let commit, let file):
            targetKey = "commit|\(commit.sha)|\(file.path)"
        case .revisions(let base, let target, let file):
            targetKey = "revisions|\(base)|\(target)|\(file.path)"
        case .fileVersions(let base, let target, let file):
            targetKey = "blobs|\(base)|\(target)|\(file.originalPath)|\(file.path)"
        case .recovery(let source):
            targetKey = "recovery|\(source.commit)|\(source.path)"
        case nil:
            targetKey = "none"
        }
        return "\(repoURL?.path ?? "")|\(targetKey)|\(showWhitespaceChanges)|\(allowLarge)|\(reloadNonce)"
    }

    var body: some View {
        panes
            .onChange(of: findModel?.diffMoreLinesToken ?? 0) { _, _ in
                contextLines = DiffContext.stepped(contextLines, by: 1)
            }
            .onChange(of: findModel?.diffFewerLinesToken ?? 0) { _, _ in
                contextLines = DiffContext.stepped(contextLines, by: -1)
            }
            .task(id: loadKey) {
                await loadDiff()
            }
            .confirmationDialog(
                pendingDiscard?.title ?? "",
                isPresented: Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } })
            ) {
                Button("Discard", role: .destructive) {
                    if let lines = pendingDiscard?.lines { applyPatch(indices: lines, mode: .discard, confirmed: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The changes are removed from the file on disk. This cannot be undone.")
            }
    }

    private var panes: some View {
        VStack(spacing: 0) {
            if let target {
                header(for: target)
                if isFinding && result?.textDiff != nil {
                    findBar
                }
                if let patchError {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticColor.error)
                        Text(patchError)
                            .font(.scaled(.caption))
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") { self.patchError = nil }
                            .zoomedButtonStyle(.borderless)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    .background(Surface.errorFill)
                    .overlay(alignment: .bottom) { Divider() }
                }
                // Without a frame of its own, a short placeholder leaves the header floating in the middle of the pane.
                content(for: target)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if selectedFileCount > 1 {
                ContentUnavailableView(
                    "\(selectedFileCount) Files Selected",
                    systemImage: "doc.on.doc",
                    description: Text("Select one file to see its changes.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No File Selected", systemImage: "doc.text")
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: target) { _, _ in
            allowLarge = false
            selectedLineIndices = []
            lastClickedIndex = nil
            patchError = nil
            currentMatchCursor = 0
            resetHunkNavigation()
        }
        .onChange(of: activeFindQuery) { _, _ in
            currentMatchCursor = 0
        }
        .onChange(of: activeFindCaseSensitive) { _, _ in
            currentMatchCursor = 0
        }
        .onChange(of: sideBySide) { _, _ in
            currentMatchCursor = 0
            resetHunkNavigation()
            updateRows()
        }
        .onChange(of: findModel?.focusDiffFindToken ?? 0) { _, _ in
            if isFinding {
                findFieldFocused = true
            }
        }
        .onChange(of: findModel?.diffFindNextToken ?? 0) { _, _ in
            stepMatch(delta: 1)
        }
        .onChange(of: findModel?.diffFindPreviousToken ?? 0) { _, _ in
            stepMatch(delta: -1)
        }
        .onChange(of: findModel?.diffNextHunkToken ?? 0) { _, _ in
            stepHunk(delta: 1)
        }
        .onChange(of: findModel?.diffPreviousHunkToken ?? 0) { _, _ in
            stepHunk(delta: -1)
        }
    }

    private func openFind() {
        if let findModel {
            findModel.requestFindInDiff()
        } else {
            localIsFinding = true
        }
        findFieldFocused = true
    }

    private func closeFind() {
        if let findModel {
            findModel.closeFindInDiff()
        } else {
            localIsFinding = false
            localFindQuery = ""
        }
        currentMatchCursor = 0
        findFieldFocused = false
    }

    private func stepMatch(delta: Int) {
        let count = matchIndices.count
        guard count > 0 else { return }
        currentMatchCursor = (currentMatchCursor + delta + count) % count
    }

    private func updateRows() {
        viewport.rows = sideBySide ? sideBySideRows.map(DiffRowKey.init) : (result?.textDiff?.lines ?? []).map(DiffRowKey.init)
    }

    /// Row index of each hunk's `@@` line in the current layout.
    private var hunkRows: [Int] {
        if sideBySide {
            return sideBySideRows.indices.filter { sideBySideRows[$0].old?.type == .indicator }
        }
        guard let lines = result?.textDiff?.lines else { return [] }
        return lines.indices.filter { lines[$0].type == .indicator }
    }

    private func stepHunk(delta: Int) {
        let rows = hunkRows
        guard let position = HunkNavigation.step(
            starts: rows,
            active: hunkJump?.position,
            visible: viewport.visibleRows,
            delta: delta
        ) else { return }
        hunkJump = HunkJump(position: position, row: rows[position], token: (hunkJump?.token ?? 0) + 1)
    }

    private func rowIDs(_ row: Int) -> [Int] {
        if sideBySide { return sideBySideRows.indices.contains(row) ? [sideBySideRows[row].old, sideBySideRows[row].new].compactMap { $0?.id } : [] }
        return result?.textDiff?.lines.indices.contains(row) == true ? [result?.textDiff?.lines[row].id].compactMap { $0 } : []
    }

    private var rowCount: Int { sideBySide ? sideBySideRows.count : result?.textDiff?.lines.count ?? 0 }

    private func stepComment(delta: Int, in comments: DiffLineComments) {
        let rows = (0..<rowCount).filter { rowIDs($0).contains(where: comments.lines.contains) }
        guard let position = HunkNavigation.step(starts: rows, active: commentJump, visible: viewport.visibleRows, delta: delta) else { return }
        commentJump = position
        scroll(to: rows[position])
    }

    /// Opens a comment on the first changed line from the last hunk jumped to, or else from the top of the screen.
    private func commentOnChange(_ comments: DiffLineComments, in diff: TextDiff) {
        let changed = Set(diff.lines.filter { $0.type == .added || $0.type == .deleted }.map(\.id)).intersection(comments.commentable)
        let first = hunkJump?.row ?? viewport.visibleRows?.lowerBound ?? 0
        guard let id = (min(first, rowCount)..<rowCount).lazy.compactMap({ rowIDs($0).last(where: changed.contains) }).first else { return }
        comments.start(id, id)
    }

    private func scroll(to row: Int?) {
        guard let row else { return }
        place = HunkJump(position: 0, row: row, token: (place?.token ?? 0) + 1)
    }

    private func resetHunkNavigation() {
        hunkJump = nil
        commentJump = nil
        place = nil
        viewport.visibleRows = nil
    }

    private var findBar: some View {
        let matches = matchIndices
        let displayIndex = matches.isEmpty ? 0 : (currentMatchCursor % matches.count) + 1
        return HStack(spacing: Space.sm) {
            PaneFieldWell {
                TextField("Find in diff…", text: findQueryBinding)
                    .focused($findFieldFocused)
                    .accessibilityLabel("Find in diff")
                    .onSubmit {
                        let reverse = NSEvent.modifierFlags.contains(.shift)
                        stepMatch(delta: reverse ? -1 : 1)
                    }
                    .onExitCommand { closeFind() }
                if !activeFindQuery.isEmpty {
                    Text("\(displayIndex) of \(matches.count)")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(matches.isEmpty ? SemanticColor.error : .secondary)
                }
            }

            Toggle(isOn: findCaseSensitiveBinding) {
                Text("Aa")
                    .font(.scaled(.caption).weight(.semibold))
            }
            .toggleStyle(.button)
            .controlSize(Zoom.controlSize(.small))
            .help("Match case")
            .accessibilityLabel("Case Sensitive")

            Button {
                stepMatch(delta: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .zoomedButtonStyle(.borderless)
            .disabled(matches.isEmpty)
            .help("Find previous match (⌘⇧G)")
            .accessibilityLabel("Find Previous")

            Button {
                stepMatch(delta: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .zoomedButtonStyle(.borderless)
            .disabled(matches.isEmpty)
            .help("Find next match (⌘G)")
            .accessibilityLabel("Find Next")

            Button {
                closeFind()
            } label: {
                Image(systemName: "xmark")
            }
            .zoomedButtonStyle(.borderless)
            .help("Close Find in Diff (Esc)")
            .accessibilityLabel("Close Find in Diff")
        }
        .paneHeader()
    }

    private func header(for target: DiffTarget) -> some View {
        HStack(spacing: Space.sm) {
            FileTitleLabel(title: FileTitle(path: target.path, originalPath: target.originalPath))
                .font(.scaled(.headline))
                .layoutPriority(1)
                .gridProbe("diffTitle", area: "diffHeader", edge: nil)

            if let textDiff = result?.textDiff {
                DiffStatLabel(added: textDiff.addedLines, deleted: textDiff.deletedLines)
                    .fixedSize()
            }

            Spacer(minLength: 0)

            if let ctx = localPatchContext, !sideBySide, !selectedLineIndices.isEmpty {
                let count = selectedLineIndices.count
                let noun = count == 1 ? "Line" : "Lines"
                HStack(spacing: Space.xs) {
                    if ctx.isStaged {
                        Button("Unstage \(count) \(noun)") {
                            applyPatch(indices: selectedLineIndices, mode: .unstage)
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)
                    } else {
                        Button("Stage \(count) \(noun)") {
                            applyPatch(indices: selectedLineIndices, mode: .stage)
                        }
                        .zoomedButtonStyle(.glassProminent)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)

                        Button("Discard \(count) \(noun)", role: .destructive) {
                            applyPatch(indices: selectedLineIndices, mode: .discard)
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                        .disabled(isApplyingPatch)
                    }

                    Button("Clear") {
                        selectedLineIndices = []
                        lastClickedIndex = nil
                    }
                    .zoomedButtonStyle(.borderless)
                    .controlSize(.small)
                }
            }

            headerControls(for: target)
        }
        .paneHeader()
        .gridArea("diffHeader", inset: Space.md)
    }

    private func headerControls(for target: DiffTarget) -> some View {
        HStack(spacing: Space.sm) {
            if let fileNavigation {
                HStack(spacing: 0) {
                    Button("Previous Changed File", systemImage: "chevron.left") { fileNavigation.step(-1) }
                        .disabled(!fileNavigation.canGoBack)
                        .help("Go to the previous changed file (⌃⌘←)")
                    Button("Next Changed File", systemImage: "chevron.right") { fileNavigation.step(1) }
                        .disabled(!fileNavigation.canGoForward)
                        .help("Go to the next changed file (⌃⌘→)")
                }
            }

            if result?.textDiff != nil {
                HStack(spacing: 0) {
                    Button("Previous Hunk", systemImage: "chevron.up") { stepHunk(delta: -1) }
                        .help("Go to the previous hunk (⌥⌘↑)")
                    Button("Next Hunk", systemImage: "chevron.down") { stepHunk(delta: 1) }
                        .help("Go to the next hunk (⌥⌘↓)")
                }
                .disabled(hunkRows.count < 2)
            }

            if let diff = result?.textDiff, let comments = comments?(diff) {
                HStack(spacing: 0) {
                    Button("Previous Comment", systemImage: "arrow.up.message") { stepComment(delta: -1, in: comments) }
                        .disabled(comments.lines.isEmpty)
                        .help("Go to the previous comment")
                    Button("Next Comment", systemImage: "arrow.down.message") { stepComment(delta: 1, in: comments) }
                        .disabled(comments.lines.isEmpty)
                        .help("Go to the next comment")
                    Button("Comment on Change", systemImage: "plus.bubble") { commentOnChange(comments, in: diff) }
                        .keyboardShortcut(.commentOnLine)
                        .disabled(comments.commentable.isEmpty || comments.isWriting)
                        .help(Shortcut.commentOnLine.help("Comment on the first line of this change"))
                }
            }

            HStack(spacing: 2) {
                // Also while too large: all lines can be why.
                if result?.textDiff != nil || result?.isTooLarge == true {
                    contextOptions
                }
                if result?.textDiff != nil {
                    Toggle("Find in Diff", systemImage: "magnifyingglass", isOn: Binding(
                        get: { isFinding },
                        set: { $0 ? openFind() : closeFind() }
                    ))
                    .help(isFinding ? "Close Find in Diff (Esc)" : "Find in diff (⌘⌥⇧F)")
                }
                if showsTextControls {
                    // Filled while something is left out of the diff, not in the normal state.
                    Toggle("Hide Whitespace Changes", systemImage: "paragraphsign", isOn: Binding(
                        get: { !showWhitespaceChanges },
                        set: { showWhitespaceChanges = !$0 }
                    ))
                    .help(showWhitespaceChanges ? "Hide whitespace changes" : "Show whitespace changes")
                    Toggle("Show Side by Side", systemImage: "rectangle.split.2x1", isOn: $sideBySide)
                        .help(sideBySide ? "Show changes in one column" : "Show changes side by side")
                }
                if let findModel {
                    fileActionsMenu(for: target, model: findModel)
                }
            }
            .toggleStyle(.quietIcon)
        }
        .buttonStyle(.quietIcon)
        .fixedSize()
    }

    /// Whitespace and side by side mean nothing for a file without lines. They stay when hiding whitespace left no text.
    private var showsTextControls: Bool {
        guard let result else { return true }
        return !result.isBinary && !result.isSubmoduleChange && result.lfsDiff == nil
    }

    private var contextOptions: some View {
        Button("Lines Around Changes", systemImage: "arrow.up.and.down.text.horizontal") { showsContextOptions.toggle() }
            .help("Choose how many lines to show around changes")
            .onChange(of: findModel?.showsDiffContextOptionsToken ?? 0) { _, _ in showsContextOptions = true }
            .popover(isPresented: $showsContextOptions, arrowEdge: .bottom) {
                DiffContextOptions(contextLines: $contextLines)
            }
    }

    private func fileActionsMenu(for target: DiffTarget, model: RepoModel) -> some View {
        let path = target.path
        let blameRevision = Self.blameRevision(for: target)
        let exists = model.fileExistsOnDisk(path)
        let isUncommitted = if case .local(let change, _) = target { Self.isNewLocalFile(change) } else { false }
        return QuietOverflowMenu(title: "File actions") {
            Button("Blame") {
                if let blameRevision { model.activeSheet = .blame(path: path, revision: blameRevision) }
            }
            .disabled(blameRevision == nil)
            Button("File History") { model.activeSheet = .fileHistory(path: path, isDirectory: false) }
                .disabled(isUncommitted)
            Divider()
            Button("Open File") { model.openFile(path) }
                .disabled(!exists)
            Button("Show in Finder") { model.revealFile(path) }
                .disabled(!exists)
            Divider()
            Button("Copy Path") { model.copyToPasteboard(path) }
        }
    }

    private static func isNewLocalFile(_ change: LocalChange) -> Bool {
        change.index == .added || change.workTree == .untracked || change.workTree == .added
    }

    /// Revision to blame `target` at, or nil when the file does not exist there.
    private static func blameRevision(for target: DiffTarget) -> String? {
        switch target {
        case .local(let change, _):
            Self.isNewLocalFile(change) ? nil : change.committedRevision
        case .commit(let commit, let file):
            file.status == "D" ? nil : commit.sha
        case .revisions(_, let end, let file), .fileVersions(_, let end, let file):
            file.status == "D" || end.isEmpty ? nil : end
        case .recovery:
            nil
        }
    }

    @ViewBuilder
    private func content(for target: DiffTarget) -> some View {
        if showLoading && result == nil {
            ProgressView("Loading Diff…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result {
            if result.isBinary, ImageDiff.isImage(target.path), !target.isRecovery, let repoURL {
                ImageDiffView(target: target, repoURL: repoURL)
                    .id("\(result.oldHash)|\(result.newHash)")
            } else if result.isBinary {
                ContentUnavailableView(
                    "Binary File",
                    systemImage: "doc.zipper",
                    description: result.binaryInfo.map { Text(SizeChange.text(old: $0.oldSize, new: $0.newSize)) }
                )
                .zoomedEmptyState()
            } else if result.isTooLarge {
                ContentUnavailableView {
                    Label("Diff Too Large to Show", systemImage: "doc.badge.ellipsis")
                } actions: {
                    Button("Show Anyway") {
                        allowLarge = true
                    }
                }
                .zoomedEmptyState()
            } else if result.isSubmoduleChange {
                ContentUnavailableView("Submodule Changed", systemImage: "shippingbox")
                    .zoomedEmptyState()
            } else if let lfs = result.lfsDiff {
                LFSDiffView(diff: lfs)
            } else if let textDiff = result.textDiff {
                let matches = Set(matchIndices), comments = comments?(textDiff)
                if sideBySide {
                    SideBySideDiffBody(
                        diff: textDiff,
                        path: target.path,
                        rows: sideBySideRows,
                        highlightedLines: highlightedLines,
                        matchingRowIndices: matches,
                        activeMatchRowIndex: activeMatchIndex,
                        hunkJump: hunkJump,
                        place: place,
                        viewport: viewport,
                        comments: comments
                    )
                } else {
                    UnifiedDiffBody(
                        diff: textDiff,
                        path: target.path,
                        highlightedLines: highlightedLines,
                        matchingLineIndices: matches,
                        activeMatchLineIndex: activeMatchIndex,
                        hunkJump: hunkJump,
                        place: place,
                        viewport: viewport,
                        patchContext: localPatchContext,
                        selectedLineIndices: $selectedLineIndices,
                        lastClickedIndex: $lastClickedIndex,
                        isApplying: isApplyingPatch,
                        onApplyHunk: { indices, mode in
                            applyPatch(indices: indices, mode: mode, isHunk: true)
                        },
                        comments: comments
                    )
                }
            } else {
                ContentUnavailableView("No Text Changes", systemImage: "doc.text")
                    .zoomedEmptyState()
            }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadDiff() async {
        guard let target, let repoURL else {
            result = nil
            showLoading = false
            return
        }

        let key = contentKey
        // Same file after a status refresh: keep the diff on screen unless it really changed.
        let isRefresh = key == loadedKey && result != nil
        let contextLines = shownContextLines
        if !isRefresh { result = nil }
        showLoading = false

        let loadingTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled {
                showLoading = true
            }
        }

        let loaded = await TextDiffCommand.load(
            for: target,
            in: repoURL,
            contextLines: contextLines,
            ignoreWhitespace: !showWhitespaceChanges,
            allowLarge: allowLarge
        )

        loadingTask.cancel()
        guard !Task.isCancelled else { return }
        if isRefresh, loaded == result {
            showLoading = false
            loadedContextLines = contextLines
            return
        }
        let computedRows: [SideBySideRow]
        let computedHighlights: [Int: AttributedString]
        if let textDiff = loaded.textDiff {
            let filePath = target.path
            (computedRows, computedHighlights) = await Task.detached(priority: .userInitiated) {
                let rows = textDiff.sideBySideRows()
                let spans = WordDiff.computeSpans(for: textDiff)
                let highlights = SyntaxHighlighter.highlightDiff(textDiff, path: filePath, inlineSpans: spans)
                return (rows, highlights)
            }.value
        } else {
            computedRows = []
            computedHighlights = [:]
        }
        guard !Task.isCancelled else { return }
        showLoading = false
        let rowsBefore = viewport.rows
        let visibleBefore = viewport.visibleRows
        let keepsPlace = isRefresh && contextLines != loadedContextLines
        if isRefresh { hunkJump = nil } else { resetHunkNavigation() }
        result = loaded
        loadedKey = key
        loadedContextLines = contextLines
        diffToken += 1
        sideBySideRows = computedRows
        updateRows()
        if keepsPlace {
            scroll(to: DiffPlace.topRow(from: rowsBefore, visible: visibleBefore, to: viewport.rows))
        } else if !isRefresh, contextLines == DiffContext.allLines {
            scroll(to: hunkRows.first)
        }
        highlightedLines = computedHighlights
        selectedLineIndices = []
        lastClickedIndex = nil
    }

    private func applyPatch(indices: Set<Int>, mode: PatchApplyMode, isHunk: Bool = false, confirmed: Bool = false) {
        // Discarding cannot be undone, so it asks first, like discarding whole files.
        if mode == .discard, !confirmed {
            let noun = indices.count == 1 ? "Line" : "Lines"
            pendingDiscard = (indices, isHunk ? "Discard This Hunk?" : "Discard \(indices.count) \(noun)?")
            return
        }
        guard let repoURL,
              let ctx = localPatchContext,
              let diff = result?.textDiff,
              !indices.isEmpty,
              !isApplyingPatch else {
            return
        }
        isApplyingPatch = true
        patchError = nil
        Task {
            do {
                try await ApplyCommand.apply(lines: indices, of: ctx.change, diff: diff, mode: mode, in: repoURL)
                selectedLineIndices = []
                lastClickedIndex = nil
                isApplyingPatch = false
                reloadNonce += 1
                onWorkingCopyChanged?()
            } catch {
                isApplyingPatch = false
                patchError = "\(error)"
            }
        }
    }
}

private struct DiffContextOptions: View {
    @Binding var contextLines: Int
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Stepper(value: $contextLines, in: DiffContext.minimum...1000) {
                Text("\(contextLines) lines around changes")
                    .monospacedDigit()
            }
            .disabled(settings.value.showsAllDiffLines)
            .help("Show more or fewer lines (\(KeyLayout.label("=", [.command, .control])) and ⌃⌘-)")

            Toggle("Show All Lines", isOn: $settings.value.showsAllDiffLines)
                .toggleStyle(.checkbox)
        }
        .padding(Space.lg)
        .fixedSize()
        .noInitialFocus()
    }
}
