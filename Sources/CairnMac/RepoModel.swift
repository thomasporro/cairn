import Foundation
import GitCore
import Observation
import SwiftUI

enum SidebarSelection: Hashable {
    case localChanges
    case allBranches
    case stashes
    case branch(String)
}

struct SelectedChangeTarget: Equatable {
    let change: LocalChange
    let isStaged: Bool
}

@MainActor @Observable
final class RepoModel {
    let recentStore: RecentRepositoryStore
    let uiStateStore: RepoUIStateStore
    private var watcher: RepoWatcher?

    var recentRepositories: [RepositoryEntry] = []
    var recentGroups: [String] = []
    var submodules: [Submodule] = []
    /// Linked worktrees, without the one this repository is.
    var worktrees: [Worktree] = []
    /// Set by LauncherModel so a submodule opens as its own tab.
    var openInTab: ((URL) -> Void)?
    var url: URL?
    var sidebarSelection: SidebarSelection? = .allBranches

    var branches: [Branch] = []
    var localBranchTree: [BranchTreeNode] = []
    var remoteBranchTree: [BranchTreeNode] = []
    var uiState = RepoUIState()
    /// Stored separately from `uiState` so expanding a folder does not invalidate unrelated sidebar views.
    var expandedNodes: Set<String> = []
    var collapsedSections: Set<String> = ["tags"]
    var remotes: [Remote] = []
    var tags: [Tag] = []
    var stashes: [Stash] = []
    var selectedStash: Stash.ID?
    var stashChanges: [StashFileChange] = []
    var selectedStashChange: StashFileChange.ID?
    var stashSearchFilter = ""
    static let commitPageSize = 2000

    private struct CachedCommitPayload: Sendable {
        let details: CommitDetails?
        let signature: CommitSignature?
        let files: [FileChange]
        let stat: DiffStat?
        let parentSubjects: [String: String]
    }

    private struct InFlightLoad {
        let key: String
        let task: Task<Void, Never>
    }

    @ObservationIgnored private let commitPayloadCache = AsyncLRUCache<String, CachedCommitPayload>(capacity: 64)
    @ObservationIgnored private var commitSearchTask: Task<Void, Never>?
    @ObservationIgnored private var navigateCommitTask: Task<Void, Never>?
    @ObservationIgnored private var loadedHistoryKey: String?
    @ObservationIgnored private var loadedCommitKey: String?
    @ObservationIgnored private var inFlightLoad: InFlightLoad?
    /// Numbers every refresh by start time, so an older result never lands on top of a newer one.
    @ObservationIgnored private var lastTicket = 0
    @ObservationIgnored private var appliedReload = 0
    @ObservationIgnored private var appliedLocalChanges = 0
    @ObservationIgnored private var statusError: String?
    /// Every tab writes the same file, so saves run one at a time and in order.
    private static let uiStateQueue = DispatchQueue(label: "it.thomasporro.cairn.uistate", qos: .utility)
    private(set) var refClassifier = CommitRefResolver(branches: [], tags: [], remotesCount: 0)

    private static let graphHighlightingDefaultsKey = "cairn.graphHighlighting"

    var commits: [Commit] = []
    @ObservationIgnored var commitIndexByID: [String: Int] = [:]
    @ObservationIgnored private var lastHighlightedExtraCommit: Commit.ID?
    var headCommitID: String?
    var headSHA: String?
    var hasMoreCommits = false
    var isLoadingMoreCommits = false
    var commitGraph: CommitGraph = .empty
    @ObservationIgnored private var lastActiveGraphHighlighting: CommitGraphHighlighting = .currentBranchAndSelectedCommits
    var isShowingHistory: Bool {
        url != nil && sidebarSelection != .localChanges && sidebarSelection != .stashes
    }
    var isGraphHighlightingActive: Bool {
        graphHighlighting != .all
    }
    var graphHighlighting: CommitGraphHighlighting = {
        if let raw = UserDefaults.standard.object(forKey: "cairn.graphHighlighting") as? Int,
           let mode = CommitGraphHighlighting(rawValue: raw) {
            return mode
        }
        return .currentBranchAndSelectedCommits
    }() {
        didSet {
            guard graphHighlighting != oldValue else { return }
            if graphHighlighting != .all {
                lastActiveGraphHighlighting = graphHighlighting
            }
            UserDefaults.standard.set(graphHighlighting.rawValue, forKey: Self.graphHighlightingDefaultsKey)
            rebuildCommitGraphIfNeeded(force: true)
        }
    }

    func toggleGraphHighlighting() {
        if graphHighlighting == .all {
            graphHighlighting = lastActiveGraphHighlighting
        } else {
            lastActiveGraphHighlighting = graphHighlighting
            graphHighlighting = .all
        }
    }
    var selectedCommit: Commit.ID? {
        didSet {
            guard selectedCommit != oldValue else { return }
            rebuildCommitGraphIfNeeded(force: false)
        }
    }
    var scrollToCommitToken = 0
    var selectedCommitDetails: CommitDetails?
    var selectedCommitSignature: CommitSignature?
    /// Line totals of the selected commit; nil until git has counted them.
    var selectedCommitStat: DiffStat?
    /// Subjects of the selected commit's parents that are missing from the loaded history page.
    var selectedCommitParentSubjects: [String: String] = [:]
    var commitDetailTab: CommitDetailTab = .info
    var issueTrackerRules: [IssueTrackerRule] = []
    var files: [FileChange] = []
    var selectedCommitFile: FileChange.ID?
    /// Path selected in the commit "Files" tab; kept while moving between commits.
    var selectedRevisionFile: String?

    var activeSheet: RepoSheet?
    var inProgressState: InProgressState?
    var isLFSEnabled = false
    var gitFlow: GitFlowConfig = .empty
    var signingConfig: CommitSigningConfig = .disabled
    var bisectState: BisectState?
    var bisectMessage: String = ""
    var isMergeInProgress: Bool { inProgressState?.operation == .merge }
    var isSearchingCommits = false {
        didSet {
            if isSearchingCommits != oldValue {
                MenuCommandBridge.shared.refresh()
            }
        }
    }
    var searchMode: CommitSearchMode = .message
    var searchQuery = ""
    var searchOnlyCurrentBranch = false
    var searchCaseSensitive = false
    var searchUseRegex = false
    var searchFilterGraph = false
    var recentCommitSearches: [String] = []
    var searchResults: [Commit] = [] {
        didSet {
            searchMatchIDs = Set(searchResults.map(\.id))
            if searchResults.isEmpty != oldValue.isEmpty {
                MenuCommandBridge.shared.refresh()
            }
        }
    }
    var searchMatchIDs: Set<String> = []
    var searchMatchIndex: Int?
    var searchError: String?
    var lastExecutedSearchKey = ""
    var isSearchingCommitResults = false
    var hasRunCommitSearch = false
    var focusSearchToken = 0

    var localChangesFilter = ""
    /// Goes up on every status refresh: a file can change on disk while its status stays "modified".
    private(set) var localChangesRevision = 0
    var sidebarFilter = ""
    var focusLocalChangesFilterToken = 0
    var focusStashesFilterToken = 0
    var focusSidebarFilterToken = 0
    var commitFilesFilter = ""
    var focusCommitFilesFilterToken = 0

    var isFindingInDiff = false {
        didSet {
            if isFindingInDiff != oldValue {
                MenuCommandBridge.shared.refresh()
            }
        }
    }
    var diffFindQuery = ""
    var diffFindCaseSensitive = false
    var focusDiffFindToken = 0
    var diffFindNextToken = 0
    var diffFindPreviousToken = 0
    var diffNextHunkToken = 0
    var diffPreviousHunkToken = 0
    var nextCommitFileToken = 0
    var previousCommitFileToken = 0

    var isQuickFetching = false
    var diffSideBySide = false
    var settingsTab: SettingsTab = .appearance

    var localChanges: [LocalChange] = []
    var unstaged: [LocalChange] = []
    var staged: [LocalChange] = []
    var selectedUnstaged: Set<String> = []
    var selectedStaged: Set<String> = []
    var isStaging = false
    var isUnstaging = false
    var isCommitting = false
    var commitMessage = ""
    var useAmend = false
    var commitValidationError: String?
    var showConfirmEmptyCommit = false
    var focusCommitMessageToken = 0
    var localChangesError: String?

    var error: String?
    var toasts: [AppToast] = []

    func showToast(_ toast: AppToast) {
        toasts.removeAll { $0.title == toast.title && $0.message == toast.message }
        toasts.append(toast)
        if toasts.count > 3 {
            toasts.removeFirst(toasts.count - 3)
        }
    }

    func dismissToast(_ id: UUID) {
        toasts.removeAll { $0.id == id }
    }

    static var isStoreOverridden: Bool {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return true
        }
        return false
    }

    init(recentStore: RecentRepositoryStore? = nil, uiStateStore: RepoUIStateStore? = nil) {
        if let recentStore {
            self.recentStore = recentStore
            self.uiStateStore = uiStateStore ?? RepoUIStateStore()
        } else if let overridePath = ProcessInfo.processInfo.environment["APP_STORE"], !overridePath.isEmpty {
            let storeURL = URL(fileURLWithPath: overridePath)
            self.recentStore = RecentRepositoryStore(fileURL: storeURL)
            let stateURL = storeURL.deletingLastPathComponent().appendingPathComponent("Cairn-test-ui-states.json")
            self.uiStateStore = uiStateStore ?? RepoUIStateStore(fileURL: stateURL)
        } else {
            self.recentStore = RecentRepositoryStore()
            self.uiStateStore = uiStateStore ?? RepoUIStateStore()
        }
        self.recentRepositories = self.recentStore.load()
        self.recentGroups = self.recentStore.loadGroups()
    }

    /// Changes whenever the history must be reloaded.
    var historyKey: String {
        let filterPart = uiState.historyFilters.map { "\($0.id)=\($0.mode.rawValue)" }.joined(separator: ",")
        return "\(url?.path ?? "")|\(filterPart)"
    }

    /// Changes whenever the selected commit's files/details must be loaded.
    var selectedCommitKey: String {
        "\(url?.path ?? "")|\(selectedCommit ?? "")"
    }

    var currentBranch: Branch? {
        branches.first(where: { !$0.isRemote && $0.isCurrent })
    }

    var headSubtitle: String {
        HeadSubtitle.format(
            currentBranch: currentBranch?.name,
            headSHA: headSHA ?? headCommitID,
            tags: tags
        )
    }

    var hasLocalBranches: Bool {
        branches.contains(where: { !$0.isRemote })
    }

    var defaultRemoteName: String {
        if let upstream = currentBranch?.upstreamRemoteAndBranch?.remote,
           remotes.contains(where: { $0.name == upstream }) {
            return upstream
        }
        if remotes.contains(where: { $0.name == "origin" }) {
            return "origin"
        }
        return remotes.first?.name ?? ""
    }

    var hasConflicts: Bool {
        unstaged.contains(where: \.isConflicted)
    }

    var activeLocalChange: SelectedChangeTarget? {
        if selectedUnstaged.count == 1, let id = selectedUnstaged.first,
           let change = unstaged.first(where: { $0.id == id }) {
            return SelectedChangeTarget(change: change, isStaged: false)
        }
        if selectedStaged.count == 1, let id = selectedStaged.first,
           let change = staged.first(where: { $0.id == id }) {
            return SelectedChangeTarget(change: change, isStaged: true)
        }
        return nil
    }

    var activeCommitDiffTarget: DiffTarget? {
        guard let commit = commits.first(where: { $0.id == selectedCommit }),
              let fileID = selectedCommitFile,
              let file = files.first(where: { $0.id == fileID }) else {
            return nil
        }
        return .commit(commit, file)
    }

    var activeLocalDiffTarget: DiffTarget? {
        activeLocalChange.map { .local($0.change, isStaged: $0.isStaged) }
    }

    var activeConflictedChange: LocalChange? {
        guard let target = activeLocalChange, !target.isStaged, target.change.isConflicted else {
            return nil
        }
        return target.change
    }

    func openRepository(_ repoURL: URL) {
        let normalized = repoURL.standardizedFileURL
        // Nothing of the previous repository may stay: its commits, selection or commit message.
        if let url, url != normalized { closeRepository() }
        stopWatcher()
        inFlightLoad?.task.cancel()
        inFlightLoad = nil
        navigateCommitTask?.cancel()
        navigateCommitTask = nil
        loadedHistoryKey = nil
        loadedCommitKey = nil
        sidebarFilter = ""
        sidebarSelection = .allBranches
        scrollToCommitToken = 0
        toasts = []
        url = normalized
        uiState = uiStateStore.load(for: normalized.path)
        expandedNodes = uiState.expandedNodes
        collapsedSections = uiState.collapsedSections
        if let updated = try? recentStore.recordOpen(normalized) {
            recentRepositories = updated
        } else {
            recentRepositories = recentStore.load()
        }
        startWatcher(for: normalized)
    }

    func closeRepository() {
        stopWatcher()
        inFlightLoad?.task.cancel()
        inFlightLoad = nil
        navigateCommitTask?.cancel()
        navigateCommitTask = nil
        loadedHistoryKey = nil
        loadedCommitKey = nil
        sidebarFilter = ""
        refClassifier = CommitRefResolver(branches: [], tags: [], remotesCount: 0)
        url = nil
        branches = []
        localBranchTree = []
        remoteBranchTree = []
        uiState = RepoUIState()
        expandedNodes = []
        collapsedSections = ["tags"]
        remotes = []
        tags = []
        stashes = []
        submodules = []
        worktrees = []
        toasts = []
        selectedStash = nil
        stashChanges = []
        selectedStashChange = nil
        stashSearchFilter = ""
        commits = []
        commitIndexByID = [:]
        headCommitID = nil
        headSHA = nil
        hasMoreCommits = false
        isLoadingMoreCommits = false
        commitGraph = .empty
        selectedCommit = nil
        scrollToCommitToken = 0
        selectedCommitDetails = nil
        selectedCommitSignature = nil
        selectedCommitStat = nil
        selectedCommitParentSubjects = [:]
        selectedCommitFile = nil
        issueTrackerRules = []
        files = []
        localChanges = []
        unstaged = []
        staged = []
        selectedUnstaged = []
        selectedStaged = []
        commitMessage = ""
        useAmend = false
        commitValidationError = nil
        showConfirmEmptyCommit = false
        activeSheet = nil
        inProgressState = nil
        isLFSEnabled = false
        gitFlow = .empty
        signingConfig = .disabled
        bisectState = nil
        bisectMessage = ""
        closeCommitSearch()
        localChangesFilter = ""
        commitFilesFilter = ""
        isFindingInDiff = false
        diffFindQuery = ""
        localChangesError = nil
        error = nil
        recentRepositories = recentStore.load()
    }

    func removeRecentRepository(_ entry: RepositoryEntry) {
        if let updated = try? recentStore.remove(path: entry.path) {
            recentRepositories = updated
        }
    }

    /// Loads the repository snapshot only when the current `historyKey` has not yet been loaded.
    /// Avoids redundant `git` subprocesses when switching back to an already-loaded tab.
    func loadIfNeeded() async {
        guard url != nil else { return }
        let key = historyKey
        if loadedHistoryKey == key { return }
        if let inFlight = inFlightLoad, inFlight.key == key {
            await inFlight.task.value
            return
        }
        let task: Task<Void, Never> = Task { [weak self] in
            await self?.reload()
        }
        inFlightLoad = InFlightLoad(key: key, task: task)
        await task.value
        if inFlightLoad?.key == key {
            inFlightLoad = nil
        }
    }

    func reload() async {
        await reload(keepingError: false)
    }

    /// `keepingError` refreshes after a failed command whose message must stay visible.
    private func reload(keepingError: Bool) async {
        guard let url else { return }
        let key = historyKey
        let ticket = nextTicket()
        let limit = max(Self.commitPageSize, commits.count)
        do {
            let snapshot = try await RepositorySnapshot.load(
                in: url,
                ref: nil,
                filters: uiState.historyFilters,
                limit: limit
            )
            // Reloads overlap; one that started earlier must not replace newer state.
            guard !Task.isCancelled, historyKey == key, ticket > appliedReload else { return }
            appliedReload = ticket
            apply(snapshot, requestedLimit: limit, ticket: ticket)
            loadedHistoryKey = key
            await CommitSearch.clearCache()
            if !keepingError { error = nil }
        } catch is CancellationError {
            return
        } catch {
            guard historyKey == key else { return }
            self.error = "\(error)"
        }
    }

    private func nextTicket() -> Int {
        lastTicket += 1
        return lastTicket
    }

    func loadMoreCommits() async {
        guard let url, hasMoreCommits, !isLoadingMoreCommits else { return }
        let keyBefore = historyKey
        let filters = uiState.historyFilters
        let inProgress = inProgressState != nil
        let existing = commits
        isLoadingMoreCommits = true
        defer { isLoadingMoreCommits = false }
        do {
            let page = try await RepositorySnapshot.loadMoreCommits(
                in: url,
                ref: nil,
                filters: filters,
                isInProgress: inProgress,
                skip: existing.count,
                limit: Self.commitPageSize,
                existingCommits: existing
            )
            guard !Task.isCancelled, historyKey == keyBefore else { return }
            setCommits(page.commits, graph: page.graph)
            hasMoreCommits = page.loadedCount >= Self.commitPageSize
        } catch {
            // Keep existing commits if pagination fails.
        }
    }

    private func setCommits(_ newCommits: [Commit], graph: CommitGraph) {
        var index: [String: Int] = Dictionary(minimumCapacity: newCommits.count)
        var headID: String?
        for (i, c) in newCommits.enumerated() {
            index[c.id] = i
            if headID == nil && c.isCurrentHead {
                headID = c.id
            }
        }
        commitIndexByID = index
        headCommitID = headID
        commits = newCommits
        let extra = extraCommitForHighlighting(in: newCommits, index: index)
        lastHighlightedExtraCommit = extra
        if graphHighlighting == .currentBranchOnly || (graphHighlighting == .currentBranchAndSelectedCommits && extra == nil) {
            commitGraph = graph
        } else {
            commitGraph = CommitGraph.generate(
                commits: newCommits,
                highlighting: graphHighlighting,
                highlightExtraCommits: extra.map { [$0] } ?? []
            )
        }
    }

    private func extraCommitForHighlighting(in list: [Commit], index: [String: Int]) -> Commit.ID? {
        guard graphHighlighting == .currentBranchAndSelectedCommits,
              let selected = selectedCommit,
              let idx = index[selected],
              idx < list.count,
              !list[idx].isMerged else {
            return nil
        }
        return selected
    }

    private func rebuildCommitGraphIfNeeded(force: Bool) {
        guard !commits.isEmpty else { return }
        let extra = extraCommitForHighlighting(in: commits, index: commitIndexByID)
        if !force && extra == lastHighlightedExtraCommit {
            return
        }
        lastHighlightedExtraCommit = extra
        commitGraph = CommitGraph.generate(
            commits: commits,
            highlighting: graphHighlighting,
            highlightExtraCommits: extra.map { [$0] } ?? []
        )
    }

    private func apply(_ snapshot: RepositorySnapshot, requestedLimit: Int, ticket: Int) {
        branches = snapshot.branches
        remotes = snapshot.remotes
        tags = snapshot.tags
        refClassifier = CommitRefResolver(branches: snapshot.branches, tags: snapshot.tags, remotes: snapshot.remotes)
        stashes = snapshot.stashes
        if let currentStash = selectedStash, !stashes.contains(where: { $0.id == currentStash }) {
            selectedStash = stashes.first?.id
        } else if selectedStash == nil {
            selectedStash = stashes.first?.id
        }
        applyBranchTree(snapshot.branchTree)
        setCommits(snapshot.commits, graph: snapshot.commitGraph)
        headSHA = snapshot.headSHA ?? headCommitID
        hasMoreCommits = snapshot.commits.count >= requestedLimit
        issueTrackerRules = snapshot.issueTrackerRules
        submodules = snapshot.submodules
        worktrees = snapshot.worktrees
        isLFSEnabled = snapshot.isLFSEnabled
        gitFlow = snapshot.gitFlow
        signingConfig = snapshot.signingConfig
        bisectState = snapshot.bisectState
        if bisectState == nil { bisectMessage = "" }
        if ticket > appliedLocalChanges {
            appliedLocalChanges = ticket
            inProgressState = snapshot.inProgress
            applyLocalChanges(snapshot.localChanges)
        }
        if let selectedCommit, commitIndexByID[selectedCommit] == nil {
            self.selectedCommit = nil
            self.selectedCommitDetails = nil
            self.selectedCommitSignature = nil
            self.selectedCommitStat = nil
        }
    }

    func quickFetch() async {
        guard let url, !remotes.isEmpty, !isQuickFetching else { return }
        isQuickFetching = true
        defer { isQuickFetching = false }
        do {
            try await withWatcherSuspended {
                try await FetchCommand.fetch(remote: defaultRemoteName, allRemotes: remotes.count > 1, in: url)
            }
            await reload()
        } catch {
            self.error = "\(error)"
        }
    }

    func fetchRemote(_ remote: Remote) async {
        guard let url, !isQuickFetching else { return }
        isQuickFetching = true
        defer { isQuickFetching = false }
        do {
            try await withWatcherSuspended {
                try await FetchCommand.fetch(remote: remote.name, allRemotes: false, in: url)
            }
            await reload()
        } catch {
            self.error = "\(error)"
        }
    }

    func pruneRemote(_ remote: Remote) async {
        guard let url else { return }
        do {
            try await withWatcherSuspended {
                try await RemoteCommand.prune(name: remote.name, in: url)
            }
            await reload()
        } catch {
            self.error = "\(error)"
        }
    }

    func loadLocalChanges() async {
        guard let url else {
            applyLocalChanges([])
            return
        }
        let ticket = nextTicket()
        do {
            let out = try await Git.run(LocalChanges.args(), in: url)
            guard !Task.isCancelled, self.url == url, ticket > appliedLocalChanges else { return }
            appliedLocalChanges = ticket
            inProgressState = InProgressCommand.detect(in: url)
            applyLocalChanges(LocalChanges.parse(out))
            // A refresh must not wipe the message of a failed command, only its own.
            if localChangesError == statusError { localChangesError = nil }
            statusError = nil
        } catch is CancellationError {
            return
        } catch {
            guard self.url == url else { return }
            statusError = "\(error)"
            localChangesError = statusError
        }
    }

    func expandedBinding(for nodePath: String) -> Binding<Bool> {
        Binding(
            get: { self.expandedNodes.contains(nodePath) },
            set: { isExpanded in
                if isExpanded {
                    self.expandedNodes.insert(nodePath)
                } else {
                    self.expandedNodes.remove(nodePath)
                }
                self.persistUIState()
            }
        )
    }

    func sectionExpandedBinding(for sectionID: String) -> Binding<Bool> {
        Binding(
            get: { !self.collapsedSections.contains(sectionID) },
            set: { isExpanded in
                if isExpanded {
                    self.collapsedSections.remove(sectionID)
                } else {
                    self.collapsedSections.insert(sectionID)
                }
                self.persistUIState()
            }
        )
    }

    func hasExpandedFolders(prefix: String) -> Bool {
        expandedNodes.contains { $0.hasPrefix(prefix) }
    }

    func collapseAllFolders(prefix: String) {
        let before = expandedNodes.count
        expandedNodes = expandedNodes.filter { !$0.hasPrefix(prefix) }
        if expandedNodes.count != before {
            persistUIState()
        }
    }

    func filterMode(for pattern: String, type: HistoryFilterType) -> HistoryFilterMode {
        uiState.historyFilters.first(where: { $0.pattern == pattern && $0.type == type })?.mode ?? .none
    }

    func setHistoryFilter(pattern: String, type: HistoryFilterType, mode: HistoryFilterMode) {
        uiState.historyFilters.removeAll { $0.pattern == pattern && $0.type == type }
        if mode != .none {
            // Mirror C# Repository.cs: mixing include and exclude clears opposite mode
            if mode == .included {
                uiState.historyFilters.removeAll { $0.mode == .excluded }
            } else {
                uiState.historyFilters.removeAll { $0.mode == .included }
            }
            uiState.historyFilters.append(HistoryFilter(pattern: pattern, type: type, mode: mode))
            sidebarSelection = .allBranches
        }
        persistUIState()
    }

    func removeHistoryFilter(_ filter: HistoryFilter) {
        uiState.historyFilters.removeAll { $0.id == filter.id }
        persistUIState()
    }

    func clearHistoryFilters() {
        uiState.historyFilters.removeAll()
        persistUIState()
    }

    func persistUIState() {
        guard let url else { return }
        var state = uiState
        state.expandedNodes = expandedNodes
        state.collapsedSections = collapsedSections
        let saved = state
        let store = uiStateStore
        let path = url.path
        Self.uiStateQueue.async {
            try? store.save(saved, for: path)
        }
    }

    private func applyBranchTree(_ built: BranchTree.Result) {
        localBranchTree = built.locals
        remoteBranchTree = built.remotes
        if !built.autoExpandedPaths.isEmpty {
            expandedNodes.formUnion(built.autoExpandedPaths)
        }
        // Auto-expand first remote root on initial open when nothing is saved yet
        if expandedNodes.isEmpty {
            for r in built.remotes {
                expandedNodes.insert(r.path)
            }
            for l in built.locals where l.isFolderLike {
                expandedNodes.insert(l.path)
            }
        }
    }

    func openCommitSearch() {
        if sidebarSelection == .localChanges || sidebarSelection == .stashes {
            sidebarSelection = .allBranches
        }
        isSearchingCommits = true
        focusSearchToken += 1
    }

    func toggleCommitSearch() {
        if isSearchingCommits {
            closeCommitSearch()
        } else {
            openCommitSearch()
        }
    }

    func closeCommitSearch() {
        commitSearchTask?.cancel()
        commitSearchTask = nil
        isSearchingCommits = false
        isSearchingCommitResults = false
        searchQuery = ""
        searchResults = []
        searchMatchIndex = nil
        searchError = nil
        lastExecutedSearchKey = ""
        searchFilterGraph = false
        hasRunCommitSearch = false
    }

    var currentSearchKey: String {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(searchMode.rawValue)|\(searchOnlyCurrentBranch)|\(searchCaseSensitive)|\(searchUseRegex)|\(trimmed)"
    }

    func stepCommitSearch(delta: Int) {
        let count = searchResults.count
        guard count > 0 else { return }
        let next: Int
        if let current = searchMatchIndex, searchResults.indices.contains(current) {
            next = (current + delta + count) % count
        } else {
            next = delta >= 0 ? 0 : count - 1
        }
        searchMatchIndex = next
        selectCommit(sha: searchResults[next].sha)
    }

    func runCommitSearch(selectFirstMatch: Bool = true) async {
        commitSearchTask?.cancel()
        guard let url else { return }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            searchMatchIndex = nil
            searchError = nil
            lastExecutedSearchKey = ""
            hasRunCommitSearch = false
            isSearchingCommitResults = false
            return
        }
        recentCommitSearches = SearchFilters.recordRecentQuery(trimmed, into: recentCommitSearches)
        let mode = searchMode
        let onlyCurrent = searchOnlyCurrentBranch
        let caseSensitive = searchCaseSensitive
        let useRegex = searchUseRegex
        let executedKey = "\(mode.rawValue)|\(onlyCurrent)|\(caseSensitive)|\(useRegex)|\(trimmed)"
        isSearchingCommitResults = true
        searchError = nil

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await CommitSearch.search(
                    query: trimmed,
                    mode: mode,
                    onlyCurrentBranch: onlyCurrent,
                    caseSensitive: caseSensitive,
                    useRegex: useRegex,
                    in: url
                )
                guard !Task.isCancelled else { return }
                self.searchResults = results
                self.searchError = nil
                self.lastExecutedSearchKey = executedKey
                self.hasRunCommitSearch = true
                self.isSearchingCommitResults = false
                if results.isEmpty {
                    self.searchMatchIndex = nil
                } else if let selected = self.selectedCommit,
                          let existingIdx = results.firstIndex(where: { $0.id == selected }) {
                    self.searchMatchIndex = existingIdx
                } else {
                    self.searchMatchIndex = 0
                    if selectFirstMatch {
                        self.selectCommit(sha: results[0].sha)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.searchResults = []
                self.searchMatchIndex = nil
                self.searchError = Self.friendlySearchError(error, useRegex: useRegex)
                self.lastExecutedSearchKey = executedKey
                self.hasRunCommitSearch = true
                self.isSearchingCommitResults = false
            }
        }
        commitSearchTask = task
        await task.value
    }

    private static func friendlySearchError(_ error: Error, useRegex: Bool) -> String {
        let raw = "\(error)"
        if useRegex && (raw.localizedCaseInsensitiveContains("regex")
            || raw.localizedCaseInsensitiveContains("invalid")
            || raw.localizedCaseInsensitiveContains("parenthes")
            || raw.localizedCaseInsensitiveContains("bracket")) {
            return "Invalid regular expression"
        }
        return "Unable to search commits"
    }

    func abortMerge() async {
        await abortInProgress()
    }

    func continueInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.continueOperation(state.operation, commitMessage: commitMessage, in: url)
            }
            commitMessage = ""
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func skipInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.skipOperation(state.operation, in: url)
            }
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func abortInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.abortOperation(state.operation, in: url)
            }
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func resolveConflict(_ changes: [LocalChange], side: ConflictSide) async {
        guard let url, !changes.isEmpty else { return }
        do {
            try await withWatcherSuspended {
                try await ConflictCommand.resolve(changes: changes, side: side, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
        } catch {
            localChangesError = "\(error)"
        }
    }

    func openExternalMergeTool(for change: LocalChange) async throws {
        guard let url else { return }
        let customCmd = AppSettings.shared.value.mergeToolCommand
        try await withWatcherSuspended {
            try await ConflictCommand.openExternalMergeTool(path: change.path, customCommand: customCmd, in: url)
        }
        await loadLocalChanges()
    }

    func requestCreateBranchFromHead() {
        if let current = currentBranch {
            activeSheet = .createBranch(.branch(current))
        } else if let headCommit = headSHA.flatMap({ commitIndexByID[$0] }).map({ commits[$0] }) ?? commits.first {
            activeSheet = .createBranch(.commit(headCommit))
        }
    }

    private func linkedWorktree(forBranch branchName: String) -> Worktree? {
        worktrees.first(where: { !$0.isDetached && $0.branchName == branchName })
    }

    func requestCheckout(_ branch: Branch) {
        if branch.isRemote {
            let target = CommitCheckoutResolver.resolve(remoteBranch: branch, branches: branches)
            applyCheckoutTarget(target)
            return
        }
        guard !branch.isCurrent else { return }
        if let occupied = linkedWorktree(forBranch: branch.name) {
            showToast(
                AppToast(
                    checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                        branchName: branch.name,
                        worktreePath: occupied.path,
                        currentBranch: currentBranch?.name
                    )
                )
            )
            return
        }
        if !localChanges.isEmpty {
            activeSheet = .checkout(branch)
            return
        }
        guard let url else { return }
        let targetBranchName = branch.name
        let stayingBranchName = currentBranch?.name
        Task {
            do {
                try await withWatcherSuspended {
                    try await CheckoutCommand.checkoutBranch(targetBranchName, in: url)
                }
                await reload()
            } catch {
                showToast(
                    AppToast(
                        checkoutError: CheckoutErrorFormatter.format(
                            branchName: targetBranchName,
                            currentBranch: stayingBranchName,
                            rawError: "\(error)"
                        )
                    )
                )
            }
        }
    }

    func requestCheckout(commit: Commit) {
        let target = CommitCheckoutResolver.resolve(
            commit: commit,
            branches: branches,
            classifier: refClassifier,
            isBisecting: bisectState != nil
        )
        applyCheckoutTarget(target)
    }

    func requestCheckout(badge: CommitRefBadge, on commit: Commit) {
        if let target = CommitCheckoutResolver.resolve(
            badge: badge,
            on: commit,
            branches: branches,
            isBisecting: bisectState != nil
        ) {
            applyCheckoutTarget(target)
        } else {
            requestCheckout(commit: commit)
        }
    }

    func requestCheckoutAndFastForward(local: Branch, remote: Branch) {
        if let occupied = linkedWorktree(forBranch: local.name) {
            showToast(
                AppToast(
                    checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                        branchName: local.name,
                        worktreePath: occupied.path,
                        currentBranch: currentBranch?.name
                    )
                )
            )
            return
        }
        activeSheet = .checkoutAndFastForward(local: local, remote: remote)
    }

    private func applyCheckoutTarget(_ target: CommitCheckoutTarget) {
        switch target {
        case .noAction:
            return
        case .checkoutLocal(let branch):
            requestCheckout(branch)
        case .checkoutAndFastForward(let local, let remote):
            requestCheckoutAndFastForward(local: local, remote: remote)
        case .createFromRemote(let remote):
            activeSheet = .checkout(remote)
        case .checkoutDetached(let commit):
            activeSheet = .checkoutDetached(commit)
        }
    }

    /// Accepts a full or abbreviated SHA (blame prints short ones).
    /// If the commit is older than the currently loaded page, loads additional pages until found.
    func selectCommit(sha: String) {
        guard !sha.isEmpty else { return }
        navigateCommitTask?.cancel()
        navigateCommitTask = nil

        if selectLoadedCommitIfPresent(sha: sha) {
            return
        }

        guard hasMoreCommits else { return }
        let keyBefore = historyKey
        navigateCommitTask = Task { [weak self] in
            guard let self else { return }
            let maxPages = 15
            for _ in 0..<maxPages {
                guard !Task.isCancelled, self.historyKey == keyBefore, self.hasMoreCommits else { return }
                while self.isLoadingMoreCommits && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled, self.historyKey == keyBefore else { return }
                if self.selectLoadedCommitIfPresent(sha: sha) { return }
                await self.loadMoreCommits()
                guard !Task.isCancelled, self.historyKey == keyBefore else { return }
                if self.selectLoadedCommitIfPresent(sha: sha) { return }
            }
        }
    }

    private func selectLoadedCommitIfPresent(sha: String) -> Bool {
        if commitIndexByID[sha] != nil {
            selectedCommit = sha
            scrollToCommitToken += 1
            return true
        }
        if let commit = commits.first(where: { $0.id.hasPrefix(sha) }) {
            selectedCommit = commit.id
            scrollToCommitToken += 1
            return true
        }
        return false
    }

    /// Highlights the branch's tip commit in the full history graph without filtering it.
    func navigateToBranch(_ branch: Branch) {
        if sidebarSelection != .branch(branch.id) {
            sidebarSelection = .branch(branch.id)
        }
        if !branch.head.isEmpty {
            selectCommit(sha: branch.head)
            return
        }
        if let commit = commits.first(where: { $0.refs.contains(branch.name) }) {
            selectedCommit = commit.id
            scrollToCommitToken += 1
        }
    }

    func navigateToBranch(ref: String) {
        guard let branch = branches.first(where: { $0.ref == ref }) else { return }
        navigateToBranch(branch)
    }

    var visibleStashes: [Stash] {
        let trimmed = stashSearchFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return stashes }
        return stashes.filter {
            $0.message.localizedCaseInsensitiveContains(trimmed)
                || $0.name.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var activeStashDiffTarget: DiffTarget? {
        guard let selectedStashChange,
              let item = stashChanges.first(where: { $0.id == selectedStashChange }) else {
            return nil
        }
        return item.diffTarget
    }

    func loadStashChanges() async {
        guard let url, let selectedStash,
              let stash = stashes.first(where: { $0.id == selectedStash }) else {
            stashChanges = []
            selectedStashChange = nil
            return
        }
        do {
            let loaded = try await StashList.loadChanges(for: stash, in: url)
            guard !Task.isCancelled else { return }
            stashChanges = loaded
            if let current = selectedStashChange, !loaded.contains(where: { $0.id == current }) {
                selectedStashChange = loaded.first?.id
            } else if selectedStashChange == nil {
                selectedStashChange = loaded.first?.id
            }
        } catch {
            stashChanges = []
            selectedStashChange = nil
        }
    }

    func popStash(_ stash: Stash) async {
        guard let url else { return }
        do {
            try await withWatcherSuspended {
                try await StashCommand.pop(name: stash.name, in: url)
            }
            await reload()
        } catch {
            self.error = "\(error)"
        }
    }

    func loadFilesIfNeeded() async {
        let key = selectedCommitKey
        if loadedCommitKey == key { return }
        await loadFiles()
    }

    func loadFiles() async {
        let key = selectedCommitKey
        guard let url,
              let selectedID = selectedCommit,
              let idx = commitIndexByID[selectedID],
              idx < commits.count else {
            files = []
            selectedCommitFile = nil
            selectedCommitDetails = nil
            selectedCommitSignature = nil
            selectedCommitStat = nil
            loadedCommitKey = key
            return
        }
        // From here `files` may hold another commit's list, also when this load is cancelled halfway.
        loadedCommitKey = nil
        let commit = commits[idx]
        let cacheKey = "\(url.path)|\(commit.sha)"
        if let cached = await commitPayloadCache.get(cacheKey) {
            guard !Task.isCancelled, selectedCommit == selectedID else { return }
            files = cached.files
            selectedCommitDetails = cached.details
            selectedCommitSignature = cached.signature
            selectedCommitStat = cached.stat
            selectedCommitParentSubjects = cached.parentSubjects
            if let current = selectedCommitFile, !files.contains(where: { $0.id == current }) {
                selectedCommitFile = files.first?.id
            } else if selectedCommitFile == nil {
                selectedCommitFile = files.first?.id
            }
            loadedCommitKey = key
            return
        }
        do {
            async let diffOut = Git.run(Diff.args(for: commit), in: url)
            async let detailOut = CommitDetailCommand.load(sha: commit.sha, in: url)
            async let sigOut = CommitSignatureCommand.load(sha: commit.sha, in: url)
            async let statOut = Git.run(DiffStat.args(for: commit), in: url)
            let unloadedParents = commit.parents.filter { commitIndexByID[$0] == nil }
            async let subjectsOut = CommitDetailCommand.subjects(for: unloadedParents, in: url)
            let (out, details) = try await (diffOut, detailOut)
            let signature = await sigOut
            guard !Task.isCancelled, selectedCommit == selectedID else { return }
            let parsedFiles = await Task.detached(priority: .userInitiated) {
                Diff.parse(out)
            }.value
            guard !Task.isCancelled, selectedCommit == selectedID else { return }
            files = parsedFiles
            selectedCommitDetails = details
            selectedCommitSignature = signature
            selectedCommitStat = nil
            selectedCommitParentSubjects = [:]
            if let current = selectedCommitFile, !files.contains(where: { $0.id == current }) {
                selectedCommitFile = files.first?.id
            } else if selectedCommitFile == nil {
                selectedCommitFile = files.first?.id
            }
            // Counting lines is slow on huge commits, so the files and details above show first.
            let stat = (try? await statOut).map(DiffStat.parse)
            let parentSubjects = (try? await subjectsOut) ?? [:]
            guard !Task.isCancelled, selectedCommit == selectedID else { return }
            selectedCommitStat = stat
            selectedCommitParentSubjects = parentSubjects
            await commitPayloadCache.set(
                cacheKey,
                value: CachedCommitPayload(
                    details: details,
                    signature: signature,
                    files: parsedFiles,
                    stat: stat,
                    parentSubjects: parentSubjects
                )
            )
            loadedCommitKey = key
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, selectedCommit == selectedID else { return }
            files = []
            self.error = "\(error)"
        }
    }

    func selectUnstaged(_ ids: Set<String>) {
        selectedUnstaged = ids
        if !ids.isEmpty {
            selectedStaged = []
        }
    }

    func selectStaged(_ ids: Set<String>) {
        selectedStaged = ids
        if !ids.isEmpty {
            selectedUnstaged = []
        }
    }

    func stageSelected() async {
        let targets = unstaged.filter { selectedUnstaged.contains($0.id) }
        await stage(targets)
    }

    func stageAll() async {
        await stage(SearchFilters.filterLocalChanges(unstaged, query: localChangesFilter))
    }

    func stage(_ requested: [LocalChange]) async {
        guard let url, !requested.isEmpty, !isStaging else { return }
        isStaging = true
        defer { isStaging = false }
        let targets = await ConflictCommand.stageable(requested, in: url)
        guard !targets.isEmpty else {
            localChangesError = "Resolve the conflict before staging."
            return
        }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: unstaged)

        do {
            try await withWatcherSuspended {
                try await Staging.stage(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, unstaged.contains(where: { $0.id == nextID }) {
                selectUnstaged([nextID])
            } else {
                selectedUnstaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }

    func unstageSelected() async {
        let targets = staged.filter { selectedStaged.contains($0.id) }
        await unstage(targets)
    }

    func unstageAll() async {
        await unstage(SearchFilters.filterLocalChanges(staged, query: localChangesFilter))
    }

    func unstage(_ targets: [LocalChange]) async {
        guard let url, !targets.isEmpty, !isUnstaging else { return }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: staged)
        isUnstaging = true
        defer { isUnstaging = false }

        do {
            try await withWatcherSuspended {
                try await Staging.unstage(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, staged.contains(where: { $0.id == nextID }) {
                selectStaged([nextID])
            } else {
                selectedStaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }

    func setAmend(_ enabled: Bool) async {
        guard let url else {
            useAmend = false
            return
        }
        useAmend = enabled
        if enabled {
            do {
                commitMessage = try await CommitCommand.loadFullMessage(in: url)
                commitValidationError = nil
            } catch {
                useAmend = false
                localChangesError = "No commits to amend."
            }
        } else {
            commitMessage = ""
        }
    }

    func requestCommit() async {
        guard !isCommitting else { return }
        if commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitValidationError = "Enter a commit message."
            return
        }
        commitValidationError = nil

        if !useAmend && staged.isEmpty {
            showConfirmEmptyCommit = true
            return
        }

        await performCommit(stageAllFirst: false)
    }

    func performCommit(stageAllFirst: Bool) async {
        guard let url, !isCommitting else { return }
        if stageAllFirst, hasConflicts {
            localChangesError = "Resolve all conflicts before you stage everything and commit."
            return
        }
        isCommitting = true
        defer { isCommitting = false }

        do {
            try await withWatcherSuspended {
                if stageAllFirst && !unstaged.isEmpty {
                    try await Staging.stage(unstaged, in: url)
                }
                try await CommitCommand.commit(message: commitMessage, amend: useAmend, in: url)
            }
            commitMessage = ""
            useAmend = false
            commitValidationError = nil
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
        }
    }

    /// Menu command entry points; each checks its own preconditions.
    func showPage(_ page: SidebarSelection) {
        guard url != nil else { return }
        sidebarSelection = page
    }

    func requestFocusCommitMessage() {
        guard url != nil else { return }
        sidebarSelection = .localChanges
        focusCommitMessageToken += 1
    }

    func requestSearchCommits() {
        guard url != nil else { return }
        openCommitSearch()
    }

    /// Context-aware ⌘F: routes to the active page's primary search/filter (or re-focuses Find in Diff if open).
    func requestFind() {
        guard url != nil else { return }
        if isFindingInDiff {
            focusDiffFindToken += 1
            return
        }
        switch sidebarSelection {
        case .localChanges:
            focusLocalChangesFilterToken += 1
        case .stashes:
            focusStashesFilterToken += 1
        default:
            openCommitSearch()
        }
    }

    func requestFindInDiff() {
        guard url != nil else { return }
        isFindingInDiff = true
        focusDiffFindToken += 1
    }

    func closeFindInDiff() {
        isFindingInDiff = false
        diffFindQuery = ""
    }

    func showCommitDetailTab(_ tab: CommitDetailTab) {
        guard url != nil else { return }
        if !isShowingHistory { showPage(.allBranches) }
        commitDetailTab = tab
    }

    func requestStepHunk(delta: Int) {
        if isShowingHistory { commitDetailTab = .changes }
        if delta > 0 { diffNextHunkToken += 1 } else { diffPreviousHunkToken += 1 }
    }

    func requestStepCommitFile(delta: Int) {
        guard isShowingHistory else { return }
        commitDetailTab = .changes
        if delta > 0 { nextCommitFileToken += 1 } else { previousCommitFileToken += 1 }
    }

    func parentSubject(_ sha: String) -> String? {
        commitIndexByID[sha].map { commits[$0].subject } ?? selectedCommitParentSubjects[sha]
    }

    func requestFindNext() {
        if isFindingInDiff {
            diffFindNextToken += 1
        } else if isSearchingCommits {
            stepCommitSearch(delta: 1)
        }
    }

    func requestFindPrevious() {
        if isFindingInDiff {
            diffFindPreviousToken += 1
        } else if isSearchingCommits {
            stepCommitSearch(delta: -1)
        }
    }

    func requestFocusSidebarFilter() {
        guard url != nil else { return }
        focusSidebarFilterToken += 1
    }

    func requestFetch() {
        guard url != nil, !remotes.isEmpty else { return }
        activeSheet = .fetch
    }

    func requestPull() {
        guard url != nil, !remotes.isEmpty, currentBranch != nil else { return }
        activeSheet = .pull
    }

    func requestPush() {
        guard url != nil, !remotes.isEmpty, hasLocalBranches else { return }
        activeSheet = .push
    }

    func requestNewBranch() {
        guard url != nil else { return }
        requestCreateBranchFromHead()
    }

    func requestAddRemote() {
        guard url != nil else { return }
        activeSheet = .addRemote
    }

    func requestStash() {
        guard url != nil, !localChanges.isEmpty else { return }
        activeSheet = .stash(nil)
    }

    func requestRepositorySettings() {
        guard url != nil else { return }
        activeSheet = .repositorySettings
    }

    func requestCommandLog() {
        guard url != nil else { return }
        activeSheet = .commandLog
    }

    func requestReflog() {
        guard url != nil else { return }
        activeSheet = .reflog
    }

    func requestCleanup() {
        guard url != nil else { return }
        activeSheet = .cleanup
    }

    /// ⌘⇧↩ commit with auto-stage and ⌘⌥↩ commit & push (C# Hotkeys.Repo.CommitWithAutoStage / CommitAndPush).
    func commitFromShortcut(autoStage: Bool, push: Bool) async {
        guard url != nil else { return }
        if commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sidebarSelection = .localChanges
            commitValidationError = "Enter a commit message."
            return
        }
        commitValidationError = nil
        if !useAmend, staged.isEmpty, !(autoStage && !unstaged.isEmpty) {
            sidebarSelection = .localChanges
            showConfirmEmptyCommit = true
            return
        }
        guard !isCommitting else { return }
        await performCommit(stageAllFirst: autoStage)
        if push, localChangesError == nil, !remotes.isEmpty {
            activeSheet = .push
        }
    }

    /// ⌥↓ / ⌥↑ in History (C# Hotkeys.Repo.GoToParent / GoToChild).
    func selectParentCommit() {
        guard let commit = commits.first(where: { $0.id == selectedCommit }), let parent = commit.parents.first else { return }
        selectCommit(sha: parent)
    }

    func selectChildCommit() {
        guard let selected = selectedCommit,
              let child = commits.last(where: { $0.parents.contains(selected) }) else { return }
        selectedCommit = child.id
    }

    func discard(_ targets: [LocalChange]) async {
        guard let url, !targets.isEmpty else { return }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: unstaged)

        do {
            try await withWatcherSuspended {
                try await DiscardCommand.discard(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, unstaged.contains(where: { $0.id == nextID }) {
                selectUnstaged([nextID])
            } else {
                selectedUnstaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }

    func withWatcherSuspended<T>(_ operation: () async throws -> T) async rethrows -> T {
        let watcher = watcher
        watcher?.suspend()
        do {
            let result = try await operation()
            watcher?.resume()
            return result
        } catch {
            // A failed command can still change things (a conflict, a hook, one of several remotes).
            watcher?.resume()
            // In its own task, because `operation` may have failed by being cancelled.
            await Task { await reload(keepingError: true) }.value
            throw error
        }
    }

    private func applyLocalChanges(_ parsed: [LocalChange]) {
        localChangesRevision += 1
        localChanges = parsed
        let newUnstaged = parsed.filter(\.isUnstaged)
        let newStaged = parsed.filter(\.isStaged)
        unstaged = newUnstaged
        staged = newStaged

        let unstagedIDs = Set(newUnstaged.map(\.id))
        let stagedIDs = Set(newStaged.map(\.id))
        selectedUnstaged = selectedUnstaged.intersection(unstagedIDs)
        selectedStaged = selectedStaged.intersection(stagedIDs)
    }

    private func startWatcher(for repoURL: URL) {
        let w = RepoWatcher(repoURL: repoURL) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.url == repoURL else { return }
                if event.contains(.refs) {
                    await self.reload()
                } else if event.contains(.workingCopy) {
                    await self.loadLocalChanges()
                }
            }
        }
        watcher = w
        w.start()
    }

    private func stopWatcher() {
        watcher?.stop()
        watcher = nil
    }
}
