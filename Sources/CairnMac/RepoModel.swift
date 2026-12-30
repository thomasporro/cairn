import Foundation
import GitCore
import Observation
import SwiftUI

enum SidebarSelection: Hashable {
    case localChanges
    case allBranches
    case stashes
    case statistics
    case branch(String)
    case tag(String)
    case remote(String)
    case pullRequest(Int)

    var isPullRequest: Bool { if case .pullRequest = self { true } else { false } }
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
    /// The commit list has the keyboard: the next tab's list takes it over (`RecentPanesView`).
    @ObservationIgnored var isHistoryFocused = false
    var focusHistoryToken = 0
    /// Above zero while a window shows this repository (`whileOnScreen`).
    @ObservationIgnored var screenCount = 0
    /// What the watcher saw change and no refresh has picked up yet.
    @ObservationIgnored private var pendingEvents: RepoWatchEvent = []
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var backgroundRefresh: Task<Void, Never>?

    var recentRepositories: [RepositoryEntry] = []
    var recentGroups: [String] = []
    var submodules: [Submodule] = []
    /// Linked worktrees, without the one this repository is.
    var worktrees: [Worktree] = []
    /// Set by LauncherModel so a submodule opens as its own tab.
    var openInTab: ((URL) -> Void)?
    var url: URL?
    var sidebarSelection: SidebarSelection? = .allBranches {
        didSet {
            switch sidebarSelection {
            case .remote, .pullRequest: break
            case .localChanges, .stashes, .statistics: page = sidebarSelection!
            case .allBranches, .branch, .tag, nil: page = .allBranches
            }
        }
    }
    /// What the main area shows. A remote has no page of its own, and a pull request opens with `openPullRequest`:
    /// selecting one keeps the page that is open.
    var page: SidebarSelection = .allBranches {
        didSet {
            // The View menu names the tabs of the page.
            if page.isPullRequest != oldValue.isPullRequest { MenuCommandBridge.shared.refresh() }
            if !page.isPullRequest { pagesBehindPullRequest = [] }
        }
    }
    /// Where Back goes from the page of a pull request, the last one first.
    var pagesBehindPullRequest: [SidebarSelection] = []
    /// Every one opened, the last one first.
    var pullRequestPages: [PullRequestPageModel] = []
    /// Statistics page choices, kept while switching pages. A nil branch counts all branches and remotes.
    var statisticsPeriod: StatisticsPeriod = .year
    var statisticsBranch: String?
    var statisticsAuthor: String?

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
    @ObservationIgnored var commitSearchTask: Task<Void, Never>?
    @ObservationIgnored var navigateCommitTask: Task<Void, Never>?
    @ObservationIgnored private var loadedHistoryKey: String?
    @ObservationIgnored private(set) var loadedCommitKey: String?
    @ObservationIgnored private var inFlightLoad: InFlightLoad?
    /// Numbers every refresh by start time, so an older result never lands on top of a newer one.
    @ObservationIgnored private var lastTicket = 0
    @ObservationIgnored private var recoveryPreparedAt = Date.distantPast
    @ObservationIgnored private var appliedReload = 0
    @ObservationIgnored private var appliedLocalChanges = 0
    @ObservationIgnored private var statusError: String?
    /// Every tab writes the same file, so saves run one at a time and in order.
    private static let uiStateQueue = DispatchQueue(label: "it.thomasporro.cairn.uistate", qos: .utility)
    /// Nil until the first load, when no filter can be judged yet.
    private(set) var liveRefs: LiveRefs?
    /// False until the first `git status` of this repository ends, when an empty list does not mean "no changes" yet.
    private(set) var hasLoadedLocalChanges = false
    @ObservationIgnored private var lastCheckedOutRef: String?
    private(set) var refClassifier = CommitRefResolver(branches: [], tags: [], remotesCount: 0)

    private static let graphHighlightingDefaultsKey = "cairn.graphHighlighting"

    var commits: [Commit] = []
    @ObservationIgnored var commitIndexByID: [String: Int] = [:]
    @ObservationIgnored private var lastHighlightedExtraCommit: Commit.ID?
    var headCommitID: String?
    /// Commits the current branch's upstream does not have (`rev-list @{u}..HEAD`); empty when not ahead.
    var unpushedCommits: Set<String> = []
    var headSHA: String?
    var hasMoreCommits = false
    var isLoadingMoreCommits = false
    var commitGraph: CommitGraph = .empty
    @ObservationIgnored private var lastActiveGraphHighlighting: CommitGraphHighlighting = .currentBranchAndSelectedCommits
    var isShowingHistory: Bool {
        url != nil && page == .allBranches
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
    var commitSelection = CommitSelection() {
        didSet {
            guard commitSelection.lead != oldValue.lead else { return }
            showsContainingRefs = false
            rebuildCommitGraphIfNeeded(force: false)
        }
    }
    /// The commit in the detail pane. Setting it selects only that one.
    var selectedCommit: Commit.ID? {
        get { commitSelection.lead }
        set {
            let selection = CommitSelection(newValue)
            if selection != commitSelection { commitSelection = selection }
        }
    }
    var showsContainingRefs = false
    /// The commit whose "+N" is open in History, listing all its branches and tags.
    var allRefsCommit: Commit.ID?
    /// The last commit looked up; no result yet while git runs.
    var containingRefs: (sha: Commit.ID, result: Result<ContainingRefs, any Error>?)?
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

    var activeSheet: RepoSheet? {
        // Pull or Push must not race a background fetch for git's ref locks.
        didSet { if activeSheet != nil { autoFetchTask?.cancel() } }
    }
    var inProgressState: InProgressState?
    /// The kept stash whose changes were put back with conflicts (`uiState.stashConflict`).
    var stashConflict: Stash?
    var isLFSEnabled = false
    var gitFlow: GitFlowConfig = .empty
    var signingConfig: CommitSigningConfig = .disabled
    /// Who commits here. nil until it is known.
    var commitIdentity: CommitIdentity?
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
    var diffMoreLinesToken = 0
    var diffFewerLinesToken = 0
    var showsDiffContextOptionsToken = 0
    var nextCommitFileToken = 0
    var previousCommitFileToken = 0

    var isQuickFetching = false
    /// The remote being fetched or pruned from its sidebar menu; its row shows a spinner named `title`.
    var remoteActivity: (remote: String, title: String)?
    var showsFetchCheckmark = false
    @ObservationIgnored var fetchCheckmarkTask: Task<Void, Never>?
    @ObservationIgnored var autoFetchTask: Task<Void, any Error>?
    /// Also set by a background check. In the past, so a repository is checked soon after it opens.
    @ObservationIgnored var lastFetchDate = Date.distantPast
    /// Remote-tracking refs the last check found behind their remote, with the commit they were on ("" when missing).
    var outdatedRefs: [String: String] = [:]
    /// Of the repository's host, whatever the filter shows (`RepoModel+PullRequests.swift`).
    var pullRequests = PullRequestList()
    /// nil on a host Cairn has no pull requests for.
    var pullRequestContext: GitHostingContext?
    var pullRequestsByBranch: [String: PullRequest] = [:]
    var pullRequestsByHead: [String: PullRequest] = [:]
    var isLoadingPullRequests = false
    var pullRequestToken = 0
    /// The pull request whose commits git gets for a checkout.
    var preparingCheckout: Int?
    @ObservationIgnored var pullRequestsChangedAt: Date?
    /// What `pullRequests` was loaded for.
    @ObservationIgnored var pullRequestSource: PullRequestKey?
    var diffSideBySide = false

    var localChanges: [LocalChange] = []
    var unstaged: [LocalChange] = []
    var staged: [LocalChange] = []
    var selectedUnstaged: Set<String> = []
    var selectedStaged: Set<String> = []
    var isStaging = false
    var isUnstaging = false
    var isCommitting = false
    var commitMessage = ""
    var amendOptions = AmendOptions()
    var useAmend: Bool {
        get { amendOptions.isOn }
        set { amendOptions.isOn = newValue }
    }
    /// The message Amend filled in, to tell it from one the user edited.
    @ObservationIgnored var amendedMessage = ""
    var commitValidationError: String?
    var showConfirmEmptyCommit = false
    var showConfirmCommit = false
    var showConfirmClearMessages = false
    /// The commit waiting for an answer in the Commit Anyway? dialog.
    @ObservationIgnored var pendingCommit = (autoStage: false, push: false)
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

    /// A failed action is reported here, over whichever page is open. `error` is only for a repository that can't load.
    func showFailure(_ title: String, _ error: any Error) {
        guard !(error is CancellationError) else { return }
        let text = "\(error)".trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = CheckoutErrorFormatter.firstMeaningfulLine(in: text) ?? "Git did not say why."
        let action = AccountFix(error).flatMap { fix in
            (fix.editor.existing ?? fix.editor.draft).map {
                ToastAction.editAccount($0, isNew: fix.editor.existing == nil, title: fix.title)
            }
        }
        showToast(AppToast(title: title, message: firstLine, details: text.contains(where: \.isNewline) ? text : nil, action: action))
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
        return "\(url?.path ?? "")|\(filterPart)|\(uiState.historyOptions)"
    }

    /// Changes whenever the selected commit's files/details must be loaded.
    var selectedCommitKey: String {
        "\(url?.path ?? "")|\(selectedCommit ?? "")"
    }

    var currentBranch: Branch? {
        branches.first(where: { !$0.isRemote && $0.isCurrent })
    }

    /// False on a new repository with no commits.
    var isDetachedHead: Bool { currentBranch == nil && headSHA != nil }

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
        lastFetchDate = .distantPast
        outdatedRefs = [:]
        uiState = Self.loadUIState(from: uiStateStore, path: normalized.path)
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
        autoFetchTask?.cancel()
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
        liveRefs = nil
        lastCheckedOutRef = nil
        expandedNodes = []
        collapsedSections = ["tags"]
        remotes = []
        pullRequests = PullRequestList()
        if case .pullRequest = page { sidebarSelection = .allBranches }
        pullRequestPages = []
        pullRequestsChangedAt = nil
        updatePullRequestBadges()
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
        hasLoadedLocalChanges = false
        unstaged = []
        staged = []
        selectedUnstaged = []
        selectedStaged = []
        commitMessage = ""
        useAmend = false
        commitValidationError = nil
        showConfirmEmptyCommit = false
        showConfirmCommit = false
        showConfirmClearMessages = false
        activeSheet = nil
        inProgressState = nil
        stashConflict = nil
        isLFSEnabled = false
        gitFlow = .empty
        signingConfig = .disabled
        commitIdentity = nil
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
        guard let url else { return }
        // Local Changes load on their own, as SourceGit refreshes them: History does not wait for `git status`.
        // Both are done when this returns.
        async let changes: Void = loadLocalChanges()
        let loaded = await reloadHistory(in: url)
        await changes
        guard loaded else { return }
        await loadUnpushedCommits()
        await refreshStashConflict()
        await loadCommitIdentity()
    }

    func loadCommitIdentity() async {
        guard let url else { return }
        let identity = await CommitIdentity.load(in: url)
        if self.url == url { commitIdentity = identity }
    }

    /// Everything but Local Changes. False when it failed or a newer load won.
    private func reloadHistory(in url: URL) async -> Bool {
        let key = historyKey
        let ticket = nextTicket()
        let limit = max(Self.commitPageSize, commits.count)
        do {
            let snapshot = try await RepositorySnapshot.load(
                in: url,
                ref: nil,
                filters: uiState.historyFilters,
                options: uiState.historyOptions,
                limit: limit,
                includeLocalChanges: false
            )
            // Reloads overlap; one that started earlier must not replace newer state.
            guard !Task.isCancelled, historyKey == key, ticket > appliedReload else { return false }
            appliedReload = ticket
            let headBefore = headSHA
            apply(snapshot, requestedLimit: limit)
            loadedHistoryKey = key
            await CommitSearch.clearCache()
            // Which results are merged depends on HEAD.
            if headSHA != headBefore, isSearchingCommits, hasRunCommitSearch {
                Task { await runCommitSearch(selectFirstMatch: false) }
            }
            error = nil
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard historyKey == key else { return false }
            self.error = "\(error)"
            return false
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
        let options = uiState.historyOptions
        let inProgress = inProgressState != nil
        let existing = commits
        isLoadingMoreCommits = true
        defer { isLoadingMoreCommits = false }
        do {
            let page = try await RepositorySnapshot.loadMoreCommits(
                in: url,
                ref: nil,
                filters: filters,
                options: options,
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
                firstParentOnly: uiState.historyOptions.firstParentOnly,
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
            firstParentOnly: uiState.historyOptions.firstParentOnly,
            highlighting: graphHighlighting,
            highlightExtraCommits: extra.map { [$0] } ?? []
        )
    }

    private func apply(_ snapshot: RepositorySnapshot, requestedLimit: Int) {
        branches = snapshot.branches
        remotes = snapshot.remotes
        updatePullRequestBadges()
        tags = snapshot.tags
        refClassifier = CommitRefResolver(branches: snapshot.branches, tags: snapshot.tags, remotes: snapshot.remotes)
        stashes = snapshot.stashes
        if let currentStash = selectedStash, !stashes.contains(where: { $0.id == currentStash }) {
            selectedStash = stashes.first?.id
        } else if selectedStash == nil {
            selectedStash = stashes.first?.id
        }
        liveRefs = LiveRefs(branches: snapshot.branches, tags: snapshot.tags)
        includeCheckedOutBranch()
        applyBranchTree(snapshot.branchTree)
        setCommits(snapshot.commits, graph: snapshot.commitGraph)
        let newHead = snapshot.headSHA ?? headCommitID
        // The message belongs to the old commit: amending would put it on another one.
        if useAmend, headSHA != nil, newHead != headSHA {
            stopAmending()
            // Local Changes may already show the amended commit: Staged goes back to the index.
            applyLocalChanges(localChanges)
        }
        headSHA = newHead
        hasMoreCommits = snapshot.commits.count >= requestedLimit
        issueTrackerRules = snapshot.issueTrackerRules
        submodules = snapshot.submodules
        worktrees = snapshot.worktrees
        isLFSEnabled = snapshot.isLFSEnabled
        gitFlow = snapshot.gitFlow
        signingConfig = snapshot.signingConfig
        bisectState = snapshot.bisectState
        if bisectState == nil { bisectMessage = "" }
        let selected = selectedCommit
        var kept = commitSelection
        kept.keep(only: commitIndexByID)
        if kept != commitSelection { commitSelection = kept }
        if selectedCommit != selected {
            self.selectedCommitDetails = nil
            self.selectedCommitSignature = nil
            self.selectedCommitStat = nil
        }
    }

    /// Fetches without the sheet, from all remotes unless `options` says otherwise.
    func quickFetch(_ options: FetchOptions = FetchOptions()) async {
        let remotes = remotes.filter { options.remote == nil || $0.name == options.remote }
        guard let url, !remotes.isEmpty, !isQuickFetching else { return }
        isQuickFetching = true
        defer { isQuickFetching = false }
        do {
            try await withWatcherSuspended {
                try await FetchCommand.fetchAll(
                    remotes, prune: options.prune, noTags: options.noTags, allowsPrompts: true, in: url
                )
            }
            await reload()
            fetchFinished()
        } catch {
            showFailure("Couldn’t Fetch", error)
        }
    }

    func fetchRemote(_ remote: Remote) async {
        guard let url, !isQuickFetching, remoteActivity == nil else { return }
        isQuickFetching = true
        remoteActivity = (remote.name, "Fetching \(remote.name)")
        defer {
            isQuickFetching = false
            remoteActivity = nil
        }
        do {
            try await withWatcherSuspended {
                try await FetchCommand.fetch(remote: remote.name, in: url)
            }
            await reload()
            fetchFinished()
        } catch {
            showFailure("Couldn’t Fetch", error)
        }
    }

    func pruneRemote(_ remote: Remote) async {
        guard let url, !isQuickFetching, remoteActivity == nil else { return }
        remoteActivity = (remote.name, "Pruning \(remote.name)")
        defer { remoteActivity = nil }
        do {
            let count = try await withWatcherSuspended {
                try await RemoteCommand.prune(name: remote.name, in: url)
            }
            await reload()
            showPruneResult(count, remote: remote)
        } catch {
            showFailure("Couldn’t Prune the Remote", error)
        }
    }

    func showPruneResult(_ count: Int, remote: Remote) {
        if count == 0 {
            showToast(AppToast(kind: .info, title: "Nothing to Prune",
                               message: "All branches of \(remote.name) listed here still exist on the remote."))
        } else {
            showToast(AppToast(kind: .info, title: count == 1 ? "1 Branch Pruned" : "\(count) Branches Pruned",
                               message: "No longer on \(remote.name), so removed from the sidebar."))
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
            let parsed = await Task.detached(priority: .userInitiated) { LocalChanges.parse(out) }.value
            let amended = useAmend ? try await AmendedChanges.load(in: url) : nil
            guard !Task.isCancelled, self.url == url, ticket > appliedLocalChanges else { return }
            appliedLocalChanges = ticket
            inProgressState = InProgressCommand.detect(in: url)
            applyLocalChanges(parsed, amended: amended)
            hasLoadedLocalChanges = true
            // A refresh must not wipe the message of a failed command, only its own.
            if localChangesError == statusError { localChangesError = nil }
            statusError = nil
        } catch is CancellationError {
            return
        } catch {
            guard self.url == url else { return }
            statusError = "\(error)"
            localChangesError = statusError
            hasLoadedLocalChanges = true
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

    /// Choosing a filter leaves Focus on Current Branch, where filters have no effect.
    func setHistoryFilter(pattern: String, type: HistoryFilterType, mode: HistoryFilterMode) {
        uiState.historyOptions.focusOnCurrentBranch = false
        if type == .tag {
            uiState.historyFilters.update(pattern: pattern, type: type, mode: mode)
        } else {
            let upstream = type == .localBranch ? branches.first { $0.ref == pattern }?.filterableUpstream : nil
            uiState.historyFilters.setBranch(pattern, type: type, upstream: upstream ?? "", mode: mode)
        }
        if mode != .none { sidebarSelection = .allBranches }
        persistUIState()
    }

    func renameHistoryFilter(branch: Branch, to name: String) {
        let ref = "refs/heads/\(name)"
        uiState.historyFilters.renameBranch(from: branch.ref, to: ref)
        if lastCheckedOutRef == branch.ref { lastCheckedOutRef = ref }
        persistUIState()
    }

    func removeHistoryFilters(forDeleted deleted: [Branch], upstreamsToo: Bool) {
        for branch in deleted {
            uiState.historyFilters.update(
                pattern: branch.ref, type: branch.isRemote ? .remoteBranch : .localBranch, mode: .none
            )
            if upstreamsToo, branch.isLocal {
                uiState.historyFilters.update(pattern: branch.upstream, type: .remoteBranch, mode: .none)
            }
        }
        persistUIState()
    }

    /// A branch checked out in or outside the app joins the included ones, so `HEAD` stays in view.
    private func includeCheckedOutBranch() {
        guard let branch = currentBranch else {
            lastCheckedOutRef = lastCheckedOutRef ?? ""
            return
        }
        defer { lastCheckedOutRef = branch.ref }
        guard let last = lastCheckedOutRef, last != branch.ref else { return }
        let before = uiState.historyFilters
        uiState.historyFilters.includeCheckedOut(branch)
        if uiState.historyFilters != before { persistUIState() }
    }

    func setHistoryOption(_ option: WritableKeyPath<HistoryOptions, Bool>, _ isOn: Bool) {
        uiState.historyOptions[keyPath: option] = isOn
        if isOn { sidebarSelection = .allBranches }
        persistUIState()
    }

    func removeHistoryFilter(pattern: String, type: HistoryFilterType) {
        if uiState.historyFilters.update(pattern: pattern, type: type, mode: .none) { persistUIState() }
    }

    func clearHistoryFilters() {
        uiState.historyFilters.removeAll()
        uiState.historyOptions.showLostCommits = false
        uiState.historyOptions.firstParentOnly = false
        uiState.historyOptions.decoratedOnly = false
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

    /// For a repository without a tab. On the same queue as the saves, so none of them is lost or read too early.
    static func loadUIState(from store: RepoUIStateStore, path: String) -> RepoUIState {
        uiStateQueue.sync { store.load(for: path) }
    }

    static func changeUIState(
        in store: RepoUIStateStore, path: String, _ change: (inout RepoUIState) -> Void
    ) -> RepoUIState {
        uiStateQueue.sync {
            var state = store.load(for: path)
            change(&state)
            try? store.save(state, for: path)
            return state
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
        let hadConflicts = hasConflicts
        do {
            try await withWatcherSuspended {
                try await StashCommand.pop(stash, in: url)
            }
            await reload()
        } catch {
            // Git only says "Index was not unstashed." here.
            if hasConflicts, !hadConflicts {
                showToast(AppToast(
                    kind: .warning,
                    title: "Stash Popped with Conflicts",
                    message: "Resolve them in Local Changes. The stash is kept, so drop it when you are done.",
                    details: "\(error)"
                ))
            } else {
                showFailure("Couldn’t Pop the Stash", error)
            }
        }
    }

    /// Checks out a new branch where the stash was made and moves its changes there. Throws with the stash kept.
    func createBranch(named name: String, from stash: Stash) async throws {
        guard let url else { return }
        try await withSubmodulesFollowing {
            try await StashCommand.createBranch(from: stash.name, branch: name, in: url)
        }
        await reload()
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
            let statText = try? await statOut
            // Parsed here unless large: leaving the main actor costs a second render of the pane (~20 ms a step).
            let stat = (statText?.utf8.count ?? 0) < 64_000
                ? statText.map(DiffStat.parse)
                : await Task.detached(priority: .userInitiated) { statText.map(DiffStat.parse) }.value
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
            showFailure("Couldn’t Load the Commit", error)
        }
    }

    /// For commands that move HEAD and the files with it: submodules go to the commit the new HEAD asks for.
    func withSubmodulesFollowing(_ operation: () async throws -> Void) async throws {
        guard let url else { return }
        try await withWatcherSuspended {
            let before = try? await Submodules.outOfStep(in: url)
            do {
                try await operation()
            } catch let conflict as AutoStashConflict {
                // The command itself worked, so the sheet must close; only reapplying the stash conflicted.
                recordStashConflict(conflict.record)
                showToast(AppToast(
                    kind: .warning,
                    title: "Local Changes Reapplied with Conflicts",
                    message: "Resolve them in Local Changes, or cancel the reapply there. The stash is kept.",
                    details: conflict.gitMessage
                ))
                sidebarSelection = .localChanges
            }
            guard let before else { return }
            do {
                try await Submodules.followParent(before: before, in: url)
            } catch {
                // The command itself worked, so it must not look failed.
                showFailure("Couldn’t Update Submodules", error)
            }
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
            await Task { await reload() }.value
            throw error
        }
    }

    /// `amended` is what Staged shows while amending. It is dropped when Amend was turned off during the load.
    func applyLocalChanges(_ parsed: [LocalChange], amended: [LocalChange]? = nil) {
        localChangesRevision += 1
        localChanges = parsed
        let newUnstaged = parsed.filter(\.isUnstaged)
        let newStaged = (useAmend ? amended : nil) ?? parsed.filter(\.isStaged)
        unstaged = newUnstaged
        staged = newStaged

        let unstagedIDs = Set(newUnstaged.map(\.id))
        let stagedIDs = Set(newStaged.map(\.id))
        selectedUnstaged = selectedUnstaged.intersection(unstagedIDs)
        selectedStaged = selectedStaged.intersection(stagedIDs)
        // Many changes make the first Recover Lost Work copy slow: write the files ahead, at most every 5 minutes.
        if parsed.count >= 500, let url, Date().timeIntervalSince(recoveryPreparedAt) > 300 {
            recoveryPreparedAt = Date()
            RecoveryStore.active.prepare(in: url)
        }
    }

    private func startWatcher(for repoURL: URL) {
        let w = RepoWatcher(repoURL: repoURL) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.url == repoURL else { return }
                self.pendingEvents.formUnion(event)
                self.refreshAfterFileEvents()
            }
        }
        watcher = w
        w.start()
    }

    private func stopWatcher() {
        watcher?.stop()
        watcher = nil
        pendingEvents = []
        backgroundRefresh?.cancel()
        backgroundRefresh = nil
    }

    /// One refresh at a time: on a large repository `git status` takes longer than the watcher waits between
    /// events, so they would pile up. Behind another tab or app it is every 10 s at most (`refreshDelay`), and the
    /// history of a tab in the background waits until the tab is back.
    func refreshAfterFileEvents() {
        // A test run is never the active app.
        guard !isRefreshing, let delay = pendingEvents.refreshDelay(
            isOnScreen: screenCount > 0, isAppActive: NSApp.isActive || TestRun.isActive
        ) else { return }
        if delay == .zero {
            backgroundRefresh?.cancel()
            backgroundRefresh = nil
            refresh(pendingEvents)
        } else if backgroundRefresh == nil {
            backgroundRefresh = Task {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                backgroundRefresh = nil
                refresh(screenCount > 0 ? pendingEvents : .workingCopy)
            }
        }
    }

    private func refresh(_ events: RepoWatchEvent) {
        guard !isRefreshing else { return }
        isRefreshing = true
        pendingEvents.subtract(events)
        Task {
            if events.contains(.refs) {
                await reload()
            } else {
                await loadLocalChanges()
            }
            isRefreshing = false
            refreshAfterFileEvents()
        }
    }
}
