import GitCore
import SwiftUI

struct HistoryView: View {
    @Bindable var model: RepoModel
    @Bindable private var settings = AppSettings.shared
    @FocusState private var listFocused: Bool

    var body: some View {
        if let error = model.error {
            ContentUnavailableView("Git Error", systemImage: "exclamationmark.triangle", description: Text(error))
                .zoomedEmptyState()
        } else {
            VStack(spacing: 0) {
                if let bisect = model.bisectState {
                    bisectBanner(bisect)
                        .gridProbe("bisectBanner", area: "history")
                }

                if !model.localChanges.isEmpty {
                    localChangesBar
                }

                if HistoryFilterBar.isNeeded(for: model) {
                    HistoryFilterBar(model: model)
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

    @ViewBuilder
    private var historyBody: some View {
        let rows = model.historyRows
        if rows.isEmpty {
            if model.liveRefs == nil {
                LoadingPlaceholder("Loading Commits…")
            } else if model.isHistoryLimitedToMatches {
                ContentUnavailableView(
                    "No Matching Commits",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different query or search all branches.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gridProbe("historyList", area: "history")
            } else {
                ContentUnavailableView(
                    "No Commits",
                    systemImage: "clock",
                    description: HistoryFilterBar.isNeeded(for: model)
                        ? Text("No commit matches what History is limited to.")
                        : nil
                )
                .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gridProbe("historyList", area: "history")
            }
        } else {
            let classifier = model.refClassifier
            let searchActive = isCommitSearchActive
            let matchIDs = model.searchMatchIDs
            let highlight = activeSearchHighlight
            let batch = model.selectedBatch
            let pullRequests = model.pullRequestsByHead
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { commit in
                            // A search can find commits that aren't loaded; those have no place in the graph.
                            let loadedIndex = model.commitIndexByID[commit.id]
                            let index = loadedIndex ?? 0
                            let isSelected = model.commitSelection.contains(commit.id)
                            let place = batch == nil || !isSelected ? nil
                                : model.isHistoryLimitedToMatches ? rows.firstIndex { $0.id == commit.id } : loadedIndex
                            CommitHistoryRow(
                                model: model,
                                commit: commit,
                                index: index,
                                graph: loadedIndex == nil ? .empty : model.commitGraph,
                                isGraphHighlightingActive: model.isGraphHighlightingActive,
                                classifier: classifier,
                                useCompactBranchNames: settings.value.useCompactBranchNamesInGraph,
                                isSelected: isSelected,
                                joinsAbove: place.map { $0 > 0 && model.commitSelection.contains(rows[$0 - 1].id) } ?? false,
                                joinsBelow: place.map { $0 + 1 < rows.count && model.commitSelection.contains(rows[$0 + 1].id) } ?? false,
                                isSearchActive: searchActive,
                                isSearchMatch: searchActive && matchIDs.contains(commit.id),
                                searchHighlight: highlight,
                                pullRequest: pullRequests[commit.id],
                                badgeActionHint: { badge in
                                    badgeHint(for: badge, on: commit)
                                },
                                onDoubleClickBadge: { badge in
                                    guard RepoModel.CommitClick.current == .only else { return }
                                    model.selectedCommit = commit.id
                                    listFocused = true
                                    model.requestCheckout(badge: badge, on: commit)
                                },
                                showsAllRefs: Binding(
                                    get: { model.allRefsCommit == commit.id },
                                    set: { model.allRefsCommit = $0 ? commit.id : nil }
                                )
                            )
                            .id(commit.id)
                            .contentShape(Rectangle())
                            .onAppear {
                                if !model.searchFilterGraph && model.hasMoreCommits && index >= model.commits.count - 50 {
                                    Task { await model.loadMoreCommits() }
                                }
                            }
                            .onTapGesture(count: 2) {
                                guard RepoModel.CommitClick.current == .only else { return }
                                model.selectedCommit = commit.id
                                listFocused = true
                                model.requestCheckout(commit: commit)
                            }
                            .onPress { _ in
                                model.click(commit, .current)
                                listFocused = true
                                if searchActive, let idx = model.searchResults.firstIndex(where: { $0.id == commit.id }) {
                                    model.searchMatchIndex = idx
                                }
                            }
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityAction { model.click(commit, .only) }
                            .accessibilityAction(named: "Add to or Remove from Selection") { model.click(commit, .toggle) }
                            // Built when the menu opens, not with every row: it looks through every branch.
                            .contextMenu {
                                CommitRowMenu(model: model, commit: commit, batch: batch, classifier: classifier).showsMenuIcons()
                            }
                                }

                                if !model.searchFilterGraph && model.hasMoreCommits {
                                    HStack(spacing: Space.sm) {
                                        if model.isLoadingMoreCommits {
                                            ProgressView().controlSize(Zoom.controlSize(.small))
                                            Text("Loading more commits…")
                                                .font(.scaled(.caption))
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Button("Load More Commits") {
                                                Task { await model.loadMoreCommits() }
                                            }
                                            .zoomedButtonStyle(.borderless)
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
                        .onChange(of: listFocused) { _, focused in model.isHistoryFocused = focused }
                        .onChange(of: model.focusHistoryToken) { _, _ in listFocused = true }
                        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                            moveSelection(
                                by: press.key == .downArrow ? 1 : -1,
                                extending: press.modifiers.contains(.shift),
                                proxy: proxy
                            )
                            return .handled
                        }
                        .onShortcut(.newBranchFromCommit) {
                            guard let commit = model.singleSelectedCommit else { return false }
                            model.activeSheet = .createBranch(.commit(commit))
                            return true
                        }
                        .onShortcut(.newTagOnCommit) {
                            guard let commit = model.singleSelectedCommit else { return false }
                            model.activeSheet = .createTag(commit)
                            return true
                        }
                        .copiesText { model.selectedBatch?.shasAndSubjects ?? model.singleSelectedCommit?.shaAndSubject }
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
                    .font(.scaled(.caption).weight(.semibold))
                Text(model.bisectMessage.isEmpty ? "Started from \(bisect.startRef)" : model.bisectMessage)
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Button("Good") { Task { await model.bisectGood() } }
                .zoomedButtonStyle(.glassProminent)
                .controlSize(.small)
                .help("Mark current commit as good")
            Button("Bad") { Task { await model.bisectBad() } }
                .buttonStyle(.secondaryGlass)
                .controlSize(.small)
                .help("Mark current commit as bad")
            Button("Skip") { Task { await model.bisectSkip() } }
                .buttonStyle(.secondaryGlass)
                .controlSize(.small)
                .help("Skip current commit")
            Button("Reset", role: .destructive) { Task { await model.bisectReset() } }
                .buttonStyle(.secondaryGlass)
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
                        .font(.scaled(.caption))
                        .foregroundStyle(SemanticColor.warning)
                }
                Image(systemName: "chevron.right")
                    .font(.scaled(.caption))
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

    private func moveSelection(by delta: Int, extending: Bool, proxy: ScrollViewProxy) {
        let rows = model.historyRows
        guard !rows.isEmpty else { return }
        let currentIndex = model.selectedCommit.flatMap { id in
            model.isHistoryLimitedToMatches
                ? rows.firstIndex { $0.id == id }
                : model.commitIndexByID[id]
        } ?? -1
        let nextIndex = min(max(currentIndex + delta, 0), rows.count - 1)
        model.click(rows[nextIndex], extending ? .extend : .only)
        proxy.scrollTo(rows[nextIndex].id)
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

/// The context menu of a History row.
private struct CommitRowMenu: View {
    let model: RepoModel
    let commit: Commit
    let batch: CommitBatch?
    let classifier: CommitRefResolver

    private static let maxRefRows = 5

    var body: some View {
        if let batch, model.commitSelection.contains(commit.id) {
            CommitBatchMenu(model: model, batch: batch)
        } else {
            // One row per branch and tag, also for remote branches that share a badge with a local one.
            let refs = classifier.badges(for: commit.refs, isCommitHead: commit.isCurrentHead, compact: false)
                .filter { model.refTarget(name: $0.name, kind: $0.kind) != nil }
            let badges = classifier.badges(for: commit.refs, isCommitHead: commit.isCurrentHead)
            // The full list opens from "+N", which a row with few badges does not have.
            let isCapped = refs.count > Self.maxRefRows && badges.count > CommitHistoryRow.maxVisibleBadges
            let shownRefs = isCapped ? Array(refs.prefix(Self.maxRefRows)) : refs
            ForEach(shownRefs) { RefSubmenu(model: model, name: $0.name, kind: $0.kind) }
            if isCapped {
                Button(plain: "All Branches and Tags…") { model.allRefsCommit = commit.id }
            }
            if !refs.isEmpty { Divider() }
            Button(plain: "New Branch…") {
                model.activeSheet = .createBranch(.commit(commit))
            }
            .keyboardShortcut(.newBranchFromCommit)
            Button(plain: "New Tag…") {
                model.activeSheet = .createTag(commit)
            }
            .keyboardShortcut(.newTagOnCommit)
            if !commit.isCurrentHead {
                Divider()
                let checkoutTarget = CommitCheckoutResolver.resolve(
                    commit: commit,
                    branches: model.branches,
                    classifier: classifier,
                    isBisecting: model.bisectState != nil
                )
                // With more than one branch to choose from, their own rows have the checkout.
                let isAmbiguous = badges.filter { $0.kind == .localBranch || $0.kind == .remoteBranch }.count > 1
                switch isAmbiguous ? .noAction : checkoutTarget {
                case .checkoutLocal(let branch):
                    Button("Checkout \(branch.name)", systemImage: "checkmark.circle") {
                        model.requestCheckout(branch)
                    }
                case .checkoutAndFastForward(let local, let remote):
                    Button("Checkout & Fast-Forward \(local.name)…", systemImage: "checkmark.circle") {
                        model.requestCheckoutAndFastForward(local: local, remote: remote)
                    }
                case .createFromRemote(let remote):
                    Button("Checkout \(remote.name)…", systemImage: "checkmark.circle") {
                        model.activeSheet = .checkout(remote)
                    }
                case .checkoutDetached, .noAction:
                    EmptyView()
                }
                Button(plain: "Checkout (Detached HEAD)…") {
                    model.activeSheet = .checkoutDetached(commit)
                }
            }
            Divider()
            if let selected = model.selectedCommit, selected != commit.id {
                Button(plain: "Compare with Selected") {
                    model.activeSheet = .compare(start: selected, end: commit.id)
                }
            }
            if let headID = model.headCommitID, headID != commit.id {
                Button(plain: "Compare with HEAD") {
                    model.activeSheet = .compare(start: commit.id, end: headID)
                }
            }
            Button(plain: "Compare with Working Tree") {
                model.activeSheet = .compare(start: commit.id, end: "")
            }
            Divider()
            Button(plain: "Cherry-Pick…") {
                model.activeSheet = .cherryPick([commit])
            }
            Button(plain: "Revert…") {
                model.activeSheet = .revert(commit)
            }
            if let current = model.currentBranch {
                Divider()
                Button(plain: "Reset \(current.name) to Here…") {
                    model.activeSheet = .reset(commit)
                }
                Button(plain: "Rebase \(current.name) onto Here…") {
                    model.activeSheet = .rebase(.commit(commit))
                }
                Button(plain: "Interactive Rebase from Here…") {
                    model.activeSheet = .interactiveRebase(commit)
                }
                // Steps on one commit of this branch; the root has no parent to rebase onto.
                if commit.isMerged, !commit.isMerge, !commit.parents.isEmpty, model.bisectState == nil {
                    Button(plain: "Reword…") { model.requestQuickRebase(.reword, on: commit) }
                    if model.canJoinParent(commit) {
                        Button(plain: "Squash into Parent…") { model.requestQuickRebase(.squash, on: commit) }
                        Button(plain: "Fixup into Parent…") { model.requestQuickRebase(.fixup, on: commit) }
                    }
                    Button(plain: "Drop…") { model.requestQuickRebase(.drop, on: commit) }
                }
                if model.unpushedCommits.contains(commit.sha), !commit.isCurrentHead {
                    Divider()
                    Button(plain: "Push up to Here…") {
                        Task { await model.pushUpToHere(commit) }
                    }
                }
            }
            Divider()
            Button(plain: "Save as Patch…") {
                model.saveCommitAsPatch(commit)
            }
            Button(plain: "Export Archive…") {
                model.activeSheet = .archive(revision: commit.id, label: commit.shortSHA)
            }
            Divider()
            if model.bisectState != nil {
                Menu(plain: "Bisect") {
                    Button("Mark Good") { Task { await model.bisectGood(commit.id) } }
                    Button("Mark Bad") { Task { await model.bisectBad(commit.id) } }
                    Button("Skip") { Task { await model.bisectSkip(commit.id) } }
                    Divider()
                    Button("Reset Bisect", role: .destructive) { Task { await model.bisectReset() } }
                }
            } else {
                Button(plain: "Start Bisect") {
                    Task { await model.startBisect() }
                }
            }
            let commitActions = model.customActions(for: .commit)
            if !commitActions.isEmpty {
                Menu(plain: "Custom Actions") {
                    ForEach(commitActions) { action in
                        Button(action.name) {
                            model.runCustomAction(action, context: model.customActionContext(commit: commit))
                        }
                    }
                }
            }
            Divider()
            Menu("Copy", systemImage: "doc.on.doc") {
                if shownRefs.count == 1, let ref = shownRefs.first {
                    Button(ref.kind == .tag ? "Copy Tag Name" : "Copy Branch Name") {
                        model.copyToPasteboard(ref.name)
                    }
                } else {
                    ForEach(shownRefs) { ref in
                        Button("Copy “\(ref.name)”") { model.copyToPasteboard(ref.name) }
                    }
                }
                if !shownRefs.isEmpty { Divider() }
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
                    model.copyToPasteboard(commit.shaAndSubject)
                }
                .keyboardShortcut(.copySelected)
                Button("Copy Author") {
                    model.copyToPasteboard(commit.email.isEmpty ? commit.author : "\(commit.author) <\(commit.email)>")
                }
            }
        }
    }
}
