import GitCore
import SwiftUI

struct HistoryView: View {
    @Bindable var model: RepoModel
    @Bindable private var settings = AppSettings.shared
    @FocusState private var listFocused: Bool

    var body: some View {
        if let error = model.error {
            ContentUnavailableView("Git Error", systemImage: "exclamationmark.triangle", description: Text(error))
        } else {
            VStack(spacing: 0) {
                if let bisect = model.bisectState {
                    bisectBanner(bisect)
                        .gridProbe("bisectBanner", area: "history")
                }

                if !model.localChanges.isEmpty {
                    localChangesBar
                }

                if !model.uiState.historyFilters.isEmpty {
                    activeFiltersBar
                        .gridProbe("historyFilters", area: "history")
                }

                historyBody
                    .overlay(alignment: .topTrailing) {
                        if model.isSearchingCommits {
                            CommitSearchBar(model: model)
                                .padding(.top, Space.sm)
                                .padding(.trailing, Space.md)
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gridArea("history", inset: 0)
        }
    }

    private var isCommitSearchActive: Bool {
        model.isSearchingCommits && model.hasRunCommitSearch && model.searchError == nil
    }

    private var activeSearchHighlight: CommitSearchHighlight? {
        guard isCommitSearchActive else { return nil }
        let trimmed = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CommitSearchHighlight(
            query: trimmed,
            mode: model.searchMode,
            caseSensitive: model.searchCaseSensitive,
            useRegex: model.searchUseRegex
        )
    }

    private var displayedCommits: [Commit] {
        if isCommitSearchActive && model.searchFilterGraph {
            return model.searchResults
        }
        return model.commits
    }

    @ViewBuilder
    private var historyBody: some View {
        let rows = displayedCommits
        if rows.isEmpty {
            if isCommitSearchActive && model.searchFilterGraph {
                ContentUnavailableView(
                    "No Matching Commits",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different query or search all branches.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gridProbe("historyList", area: "history")
            } else {
                ContentUnavailableView("No Commits", systemImage: "clock")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("historyList", area: "history")
            }
        } else {
            let classifier = model.refClassifier
            let searchActive = isCommitSearchActive
            let matchIDs = model.searchMatchIDs
            let highlight = activeSearchHighlight
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { commit in
                            // A search can find commits that aren't loaded; those have no place in the graph.
                            let loadedIndex = model.commitIndexByID[commit.id]
                            let index = loadedIndex ?? 0
                            CommitHistoryRow(
                                commit: commit,
                                index: index,
                                graph: loadedIndex == nil ? .empty : model.commitGraph,
                                isGraphHighlightingActive: model.isGraphHighlightingActive,
                                classifier: classifier,
                                useCompactBranchNames: settings.value.useCompactBranchNamesInGraph,
                                isSelected: model.selectedCommit == commit.id,
                                isSearchActive: searchActive,
                                isSearchMatch: searchActive && matchIDs.contains(commit.id),
                                searchHighlight: highlight,
                                badgeActionHint: { badge in
                                    badgeHint(for: badge, on: commit)
                                },
                                onDoubleClickBadge: { badge in
                                    model.selectedCommit = commit.id
                                    listFocused = true
                                    model.requestCheckout(badge: badge, on: commit)
                                }
                            )
                            .id(commit.id)
                            .contentShape(Rectangle())
                            .onAppear {
                                if !model.searchFilterGraph && model.hasMoreCommits && index >= model.commits.count - 50 {
                                    Task { await model.loadMoreCommits() }
                                }
                            }
                            .onTapGesture(count: 2) {
                                model.selectedCommit = commit.id
                                listFocused = true
                                model.requestCheckout(commit: commit)
                            }
                            .simultaneousGesture(TapGesture(count: 1).onEnded {
                                model.selectedCommit = commit.id
                                listFocused = true
                                if searchActive, let idx = model.searchResults.firstIndex(where: { $0.id == commit.id }) {
                                    model.searchMatchIndex = idx
                                }
                            })
                                    .contextMenu {
                                        Button("Create Branch…") {
                                            model.activeSheet = .createBranch(.commit(commit))
                                        }
                                        Button("Create Tag…") {
                                            model.activeSheet = .createTag(commit)
                                        }
                                        Divider()
                                        if let selected = model.selectedCommit, selected != commit.id {
                                            Button("Compare with Selected") {
                                                model.activeSheet = .compare(start: selected, end: commit.id)
                                            }
                                        }
                                        if let headID = model.headCommitID, headID != commit.id {
                                            Button("Compare with HEAD") {
                                                model.activeSheet = .compare(start: commit.id, end: headID)
                                            }
                                        }
                                        Button("Compare with Working Tree") {
                                            model.activeSheet = .compare(start: commit.id, end: "")
                                        }
                                        Divider()
                                        Button("Cherry-Pick…") {
                                            model.activeSheet = .cherryPick([commit])
                                        }
                                        Button("Revert…") {
                                            model.activeSheet = .revert(commit)
                                        }
                                        if let current = model.currentBranch {
                                            Divider()
                                            Button("Reset \(current.name) to Here…") {
                                                model.activeSheet = .reset(commit)
                                            }
                                            Button("Rebase \(current.name) onto Here…") {
                                                model.activeSheet = .rebase(.commit(commit))
                                            }
                                            Button("Interactive Rebase from Here…") {
                                                model.activeSheet = .interactiveRebase(commit)
                                            }
                                        }
                                        if !commit.isCurrentHead {
                                            Divider()
                                            let checkoutTarget = CommitCheckoutResolver.resolve(
                                                commit: commit,
                                                branches: model.branches,
                                                classifier: classifier,
                                                isBisecting: model.bisectState != nil
                                            )
                                            switch checkoutTarget {
                                            case .checkoutLocal(let branch):
                                                Button("Checkout \(branch.name)") {
                                                    model.requestCheckout(branch)
                                                }
                                            case .checkoutAndFastForward(let local, let remote):
                                                Button("Checkout & Fast-Forward \(local.name)…") {
                                                    model.requestCheckoutAndFastForward(local: local, remote: remote)
                                                }
                                            case .createFromRemote(let remote):
                                                Button("Checkout \(remote.name)…") {
                                                    model.activeSheet = .checkout(remote)
                                                }
                                            case .checkoutDetached, .noAction:
                                                EmptyView()
                                            }
                                            Button("Checkout (Detached HEAD)…") {
                                                model.activeSheet = .checkoutDetached(commit)
                                            }
                                        }
                                        Divider()
                                        Button("Save as Patch…") {
                                            model.saveCommitAsPatch(commit)
                                        }
                                        Button("Export Archive…") {
                                            model.activeSheet = .archive(revision: commit.id, label: commit.shortSHA)
                                        }
                                        Divider()
                                        if model.bisectState != nil {
                                            Menu("Bisect") {
                                                Button("Mark Good") { Task { await model.bisectGood(commit.id) } }
                                                Button("Mark Bad") { Task { await model.bisectBad(commit.id) } }
                                                Button("Skip") { Task { await model.bisectSkip(commit.id) } }
                                                Divider()
                                                Button("Reset Bisect", role: .destructive) { Task { await model.bisectReset() } }
                                            }
                                        } else {
                                            Button("Start Bisect") {
                                                Task { await model.startBisect() }
                                            }
                                        }
                                        let commitActions = model.customActions(for: .commit)
                                        if !commitActions.isEmpty {
                                            Menu("Custom Actions") {
                                                ForEach(commitActions) { action in
                                                    Button(action.name) {
                                                        model.runCustomAction(action, context: model.customActionContext(commit: commit))
                                                    }
                                                }
                                            }
                                        }
                                        Divider()
                                        Menu("Copy") {
                                            Button("Copy SHA") {
                                                model.copyToPasteboard(commit.id)
                                            }
                                            Button("Copy Short SHA") {
                                                model.copyToPasteboard(commit.shortSHA)
                                            }
                                            Button("Copy Subject") {
                                                model.copyToPasteboard(commit.subject)
                                            }
                                            Button("Copy Commit Message") {
                                                Task { await model.copyCommitFullMessage(commit) }
                                            }
                                            Button("Copy SHA and Subject") {
                                                model.copyToPasteboard("\(commit.shortSHA) - \(commit.subject)")
                                            }
                                            Button("Copy Author") {
                                                model.copyToPasteboard(commit.email.isEmpty ? commit.author : "\(commit.author) <\(commit.email)>")
                                            }
                                        }
                                    }
                                }

                                if !model.searchFilterGraph && model.hasMoreCommits {
                                    HStack(spacing: Space.sm) {
                                        if model.isLoadingMoreCommits {
                                            ProgressView().controlSize(.small)
                                            Text("Loading more commits…")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Button("Load More Commits") {
                                                Task { await model.loadMoreCommits() }
                                            }
                                            .buttonStyle(.borderless)
                                            .controlSize(.small)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, Space.sm)
                                }
                            }
                        }
                        .background(Surface.editor)
                        .clipped()
                        .focusable()
                        .focusEffectDisabled()
                        .focused($listFocused)
                        .onKeyPress(.downArrow) {
                            moveSelection(by: 1, proxy: proxy)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            moveSelection(by: -1, proxy: proxy)
                            return .handled
                        }
                        .task(id: model.scrollToCommitToken) {
                            guard model.scrollToCommitToken > 0, let target = model.selectedCommit else { return }
                            await Task.yield()
                            proxy.scrollTo(target, anchor: .center)
                        }
                        .gridProbe("historyList", area: "history")
                    }
                }
    }

    private func bisectBanner(_ bisect: BisectState) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass.circle.fill")
                .foregroundStyle(SemanticColor.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Bisect in progress")
                    .font(.caption.weight(.semibold))
                Text(model.bisectMessage.isEmpty ? "Started from \(bisect.startRef)" : model.bisectMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Button("Good") { Task { await model.bisectGood() } }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .help("Mark current commit as good")
            Button("Bad") { Task { await model.bisectBad() } }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Mark current commit as bad")
            Button("Skip") { Task { await model.bisectSkip() } }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Skip current commit")
            Button("Reset", role: .destructive) { Task { await model.bisectReset() } }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("Stop bisect and return to original branch")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.warningFill)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var localChangesBar: some View {
        Button {
            model.sidebarSelection = .localChanges
        } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(Palette.accent)
                Text("Local Changes")
                    .fontWeight(.medium)
                Text("(\(model.localChanges.count))")
                    .foregroundStyle(.secondary)
                Spacer()
                if model.hasConflicts {
                    Label("Conflict", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(SemanticColor.warning)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .gridProbe("localChangesBar", area: "history")
    }

    private var activeFiltersBar: some View {
        HStack(spacing: Space.sm) {
            Text("Filtered by:")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ForEach(model.uiState.historyFilters) { filter in
                        HStack(spacing: Space.xs) {
                            Image(systemName: filter.mode == .included ? "eye.fill" : "eye.slash")
                                .font(.caption2)
                            Text(filter.displayName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Button {
                                model.removeHistoryFilter(filter)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .help("Remove filter")
                            .accessibilityLabel("Remove \(filter.displayName) filter")
                        }
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 2)
                        .foregroundStyle(filter.mode == .included ? Palette.accentText : SemanticColor.warning)
                        .background(
                            filter.mode == .included ? Surface.refFill : Surface.warningFill,
                            in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                        )
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: Space.xs)

            Button("Clear filter") {
                model.clearHistoryFilters()
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, Space.md)
        .frame(height: Layout.historyHeaderHeight + Space.xs)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func moveSelection(by delta: Int, proxy: ScrollViewProxy) {
        let rows = displayedCommits
        guard !rows.isEmpty else { return }
        let currentIndex = model.selectedCommit.flatMap { id in
            isCommitSearchActive && model.searchFilterGraph
                ? rows.firstIndex { $0.id == id }
                : model.commitIndexByID[id]
        } ?? -1
        let nextIndex = min(max(currentIndex + delta, 0), rows.count - 1)
        let nextID = rows[nextIndex].id
        model.selectedCommit = nextID
        proxy.scrollTo(nextID)
    }

    private func badgeHint(for badge: CommitRefBadge, on commit: Commit) -> String? {
        guard let target = CommitCheckoutResolver.resolve(
            badge: badge,
            on: commit,
            branches: model.branches,
            isBisecting: model.bisectState != nil
        ) else {
            return nil
        }
        switch target {
        case .noAction:
            return nil
        case .checkoutLocal(let branch):
            return "Double-click to checkout \(branch.name)"
        case .checkoutAndFastForward(let local, _):
            return "Double-click to checkout & fast-forward \(local.name)"
        case .createFromRemote:
            return "Double-click to create local branch"
        case .checkoutDetached:
            return "Double-click to checkout detached HEAD"
        }
    }
}

private struct CommitSearchHighlight {
    let query: String
    let mode: CommitSearchMode
    let caseSensitive: Bool
    let useRegex: Bool

    func highlighted(_ text: String, for targetMode: CommitSearchMode) -> AttributedString {
        var attributed = AttributedString(text)
        guard mode == targetMode, !query.isEmpty else { return attributed }

        let terms: [String]
        if mode == .message && !useRegex {
            terms = query.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
        } else {
            terms = [query]
        }

        let options: String.CompareOptions = {
            var opts: String.CompareOptions = []
            if !caseSensitive { opts.insert(.caseInsensitive) }
            if useRegex && mode != .sha { opts.insert(.regularExpression) }
            return opts
        }()

        for term in terms {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: term, options: options, range: searchRange) {
                guard !range.isEmpty else { break }
                if let attrRange = Range(range, in: attributed) {
                    attributed[attrRange].backgroundColor = Surface.searchHighlightFill
                }
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return attributed
    }
}

private struct CommitHistoryRow: View {
    private static let dateStyle: Date.FormatStyle = .dateTime.year().month().day().hour().minute()

    let commit: Commit
    let index: Int
    let graph: CommitGraph
    let isGraphHighlightingActive: Bool
    let classifier: CommitRefResolver
    let useCompactBranchNames: Bool
    let isSelected: Bool
    let isSearchActive: Bool
    let isSearchMatch: Bool
    let searchHighlight: CommitSearchHighlight?
    let badgeActionHint: (CommitRefBadge) -> String?
    let onDoubleClickBadge: (CommitRefBadge) -> Void

    private var rowLayout: CommitGraphRowLayout? {
        index < graph.rowLayouts.count ? graph.rowLayouts[index] : nil
    }

    private var isHighlighted: Bool {
        rowLayout?.isHighlighted ?? commit.isMerged
    }

    /// Mirrors SourceGit (`Histories.axaml`): graph curves/dots and ref badges follow
    /// `isHighlighted` (current branch + selected commit ancestry), while row text opacity
    /// stays anchored to `commit.isMerged` (plus the actively selected row) so moving off
    /// an unmerged commit doesn't leave non-merged rows looking like active branch commits.
    private var isTextProminent: Bool {
        !isGraphHighlightingActive || commit.isMerged || isSelected
    }

    private var contentOpacity: Double {
        let base: Double = isTextProminent ? 1 : 0.65
        if isSearchActive && !isSearchMatch && !isSelected {
            return min(base, 0.42)
        }
        return base
    }

    private var badgeOpacity: Double {
        let base: Double = isHighlighted ? 1 : 0.82
        if isSearchActive && !isSearchMatch && !isSelected {
            return min(base, 0.65)
        }
        return base
    }

    private var graphSlotWidth: CGFloat {
        let margin = rowLayout?.leftMargin ?? Double(Layout.graphMinWidth)
        return min(max(CGFloat(margin), Layout.graphMinWidth), Layout.graphMaxWidth)
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                CommitGraphRowCanvas(
                    graph: graph,
                    rowIndex: index,
                    rowHeight: Layout.historyRowHeight,
                    clipWidth: graphSlotWidth
                )
                .frame(width: graphSlotWidth, height: Layout.historyRowHeight)

                HStack(spacing: Space.xs) {
                    ForEach(classifier.badges(
                        for: commit.refs,
                        isCommitHead: commit.isCurrentHead,
                        compact: useCompactBranchNames
                    )) { badge in
                        RefBadgeView(badge: badge, actionHint: badgeActionHint(badge))
                            // Long ref names (CI branches) shrink before they can push the fixed columns.
                            .layoutPriority(1)
                            .saturation(isHighlighted ? 1 : 0.15)
                            .opacity(badgeOpacity)
                            .onTapGesture(count: 2) {
                                onDoubleClickBadge(badge)
                            }
                    }

                    if let searchHighlight, isSearchMatch, searchHighlight.mode == .message {
                        Text(searchHighlight.highlighted(commit.subject, for: .message))
                            .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                            .foregroundStyle(.primary)
                            .opacity(contentOpacity)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    } else {
                        Text(commit.subject)
                            .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                            .foregroundStyle(.primary)
                            .opacity(contentOpacity)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    }

                    Spacer(minLength: 0)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()

            HStack(spacing: Space.xs) {
                AuthorAvatarView(
                    name: commit.author,
                    email: commit.email,
                    size: Layout.avatarSize
                )
                if let searchHighlight, isSearchMatch, searchHighlight.mode == .author {
                    Text(searchHighlight.highlighted(commit.author, for: .author))
                        .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(commit.author)
                        .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .opacity(contentOpacity)
            .frame(width: Layout.authorColumnIdeal, alignment: .leading)

            if let searchHighlight, isSearchMatch, searchHighlight.mode == .sha {
                Text(searchHighlight.highlighted(commit.shortSHA, for: .sha))
                    .font(.system(.callout, design: .monospaced))
                    .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .opacity(contentOpacity)
                    .lineLimit(1)
                    .frame(width: Layout.shaColumnWidth, alignment: .leading)
            } else {
                Text(commit.shortSHA)
                    .font(.system(.callout, design: .monospaced))
                    .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .opacity(contentOpacity)
                    .lineLimit(1)
                    .frame(width: Layout.shaColumnWidth, alignment: .leading)
            }

            Text(commit.date, format: Self.dateStyle)
                .font(.callout.monospacedDigit())
                .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                .foregroundStyle(.primary)
                .opacity(contentOpacity)
                .lineLimit(1)
                .frame(width: Layout.dateColumnIdeal, alignment: .trailing)
        }
        .font(.body)
        .padding(.horizontal, Space.sm)
        .frame(height: Layout.historyRowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.selectionFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            .strokeBorder(Surface.selectionBorder, lineWidth: 1)
                    }
                    .padding(.horizontal, Space.xs)
            } else if isSearchMatch {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.searchMatchFill)
                    .padding(.horizontal, Space.xs)
            } else if commit.isCurrentHead {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.headRowFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            .strokeBorder(Surface.headRowBorder, lineWidth: 1)
                    }
                    .padding(.horizontal, Space.xs)
            } else {
                rowBackground
            }
        }
        .overlay(alignment: .leading) {
            if commit.isCurrentHead {
                Capsule()
                    .fill(RefBadgePalette.headFill)
                    .frame(width: Layout.headRowIndicatorWidth)
                    .padding(.vertical, Space.xs)
                    .padding(.leading, Space.xs)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    private var rowBackground: Color {
        index.isMultiple(of: 2) ? .clear : Surface.diffEmptyFill
    }

    private var accessibilityDescription: String {
        var parts: [String] = []
        if commit.isCurrentHead { parts.append("HEAD") }
        if commit.isMerge { parts.append("Merge commit") }
        if !commit.refs.isEmpty { parts.append(commit.refs.joined(separator: ", ")) }
        parts.append(commit.subject)
        parts.append(commit.author)
        return parts.joined(separator: ", ")
    }
}

/// Draws only the graph segments, merge links, and commit dot intersecting `rowIndex`.
private struct CommitGraphRowCanvas: View {
    let graph: CommitGraph
    let rowIndex: Int
    let rowHeight: CGFloat
    let clipWidth: CGFloat

    var body: some View {
        Canvas { context, size in
            let top = CGFloat(rowIndex) * rowHeight
            let bottom = top + rowHeight
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            let bridgeStroke = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)

            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            context.translateBy(x: 0, y: -top)

            var punch = context
            punch.blendMode = .destinationOut

            // 1. Lane paths touching this row
            // Binary search skips straight to the first point near this row in O(log P).
            let minRowY = Double(rowIndex - 1)
            for idx in graph.pathIndices(forRow: rowIndex) {
                let line = graph.paths[idx]
                guard line.points.count >= 2 else { continue }
                let firstVisible = CommitGraph.firstPointIndex(in: line.points, minY: minRowY)
                let startIdx = max(1, firstVisible)
                guard startIdx < line.points.count else { continue }

                var path = Path()
                var last = CGPoint(x: line.points[startIdx - 1].x, y: line.points[startIdx - 1].y * rowHeight)
                var started = false

                for i in startIdx..<line.points.count {
                    let cur = CGPoint(x: line.points[i].x, y: line.points[i].y * rowHeight)
                    if cur.y < top - rowHeight {
                        last = cur
                        continue
                    }
                    if last.y > bottom + rowHeight {
                        break
                    }
                    if !started {
                        path.move(to: last)
                        started = true
                    }

                    if cur.x > last.x {
                        path.addQuadCurve(to: cur, control: CGPoint(x: cur.x, y: last.y))
                    } else if cur.x < last.x {
                        if i < line.points.count - 1 {
                            let midY = (last.y + cur.y) / 2
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: last.x, y: midY),
                                control2: CGPoint(x: cur.x, y: midY)
                            )
                        } else {
                            path.addQuadCurve(to: cur, control: CGPoint(x: last.x, y: cur.y))
                        }
                    } else {
                        path.addLine(to: cur)
                    }
                    last = cur
                }

                if started {
                    context.stroke(path, with: .color(laneColor(line.color, highlighted: line.isHighlighted)), style: stroke)
                }
            }

            // 2. Merge links touching this row, bridged cleanly over vertical rails
            for idx in graph.linkIndices(forRow: rowIndex) {
                let link = graph.links[idx]
                let start = CGPoint(x: link.start.x, y: link.start.y * rowHeight)
                let control = CGPoint(x: link.control.x, y: link.control.y * rowHeight)
                let end = CGPoint(x: link.end.x, y: link.end.y * rowHeight)

                var path = Path()
                path.move(to: start)
                path.addQuadCurve(to: end, control: control)
                punch.stroke(path, with: .color(.black), style: bridgeStroke)
                context.stroke(path, with: .color(laneColor(link.color, highlighted: link.isHighlighted)), style: stroke)
            }

            // 3. Commit dot for this row, punched cleanly so the true row background shows through
            if rowIndex < graph.dots.count {
                let dot = graph.dots[rowIndex]
                let center = CGPoint(x: dot.center.x, y: dot.center.y * rowHeight)
                let color = laneColor(dot.color, highlighted: dot.isHighlighted)

                switch dot.type {
                case .head:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
                    let outer = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    let inner = Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)) // grid: ok graph dot
                    punch.fill(halo, with: .color(.black))
                    context.stroke(outer, with: .color(color), lineWidth: 2)
                    context.fill(inner, with: .color(color))
                case .merge:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
                    let outer = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    punch.fill(halo, with: .color(.black))
                    context.fill(outer, with: .color(color))
                    var plus = Path()
                    plus.move(to: CGPoint(x: center.x, y: center.y - 3))
                    plus.addLine(to: CGPoint(x: center.x, y: center.y + 3))
                    plus.move(to: CGPoint(x: center.x - 3, y: center.y))
                    plus.addLine(to: CGPoint(x: center.x + 3, y: center.y))
                    punch.stroke(plus, with: .color(.black), lineWidth: 2)
                case .default:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    let circle = Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7)) // grid: ok graph dot
                    punch.fill(halo, with: .color(.black))
                    context.stroke(circle, with: .color(color), lineWidth: 2)
                }
            }
        }
    }

    private func laneColor(_ index: Int, highlighted: Bool) -> Color {
        highlighted ? GraphPalette.color(at: index) : .secondary.opacity(0.52)
    }
}
