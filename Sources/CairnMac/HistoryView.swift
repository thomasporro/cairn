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
