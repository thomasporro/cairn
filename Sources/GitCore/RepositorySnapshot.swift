import Foundation

/// A single consistent read of a repository's sidebar, history, working tree, and operation state.
public struct RepositorySnapshot: Sendable {
    public var branches: [Branch]
    public var remotes: [Remote]
    public var tags: [Tag]
    public var stashes: [Stash]
    public var commits: [Commit]
    public var commitGraph: CommitGraph
    public var localChanges: [LocalChange]
    public var issueTrackerRules: [IssueTrackerRule]
    public var submodules: [Submodule]
    /// Linked worktrees, excluding bare entries and the repository's own working tree.
    public var worktrees: [Worktree]
    public var inProgress: InProgressState?
    public var isLFSEnabled: Bool
    public var gitFlow: GitFlowConfig
    public var bisectState: BisectState?

    public init(
        branches: [Branch] = [],
        remotes: [Remote] = [],
        tags: [Tag] = [],
        stashes: [Stash] = [],
        commits: [Commit] = [],
        commitGraph: CommitGraph = .empty,
        localChanges: [LocalChange] = [],
        issueTrackerRules: [IssueTrackerRule] = [],
        submodules: [Submodule] = [],
        worktrees: [Worktree] = [],
        inProgress: InProgressState? = nil,
        isLFSEnabled: Bool = false,
        gitFlow: GitFlowConfig = .empty,
        bisectState: BisectState? = nil
    ) {
        self.branches = branches
        self.remotes = remotes
        self.tags = tags
        self.stashes = stashes
        self.commits = commits
        self.commitGraph = commitGraph
        self.localChanges = localChanges
        self.issueTrackerRules = issueTrackerRules
        self.submodules = submodules
        self.worktrees = worktrees
        self.inProgress = inProgress
        self.isLFSEnabled = isLFSEnabled
        self.gitFlow = gitFlow
        self.bisectState = bisectState
    }

    /// Loads all repository sections concurrently and parses them into one value.
    public static func load(
        in repo: URL,
        ref: String? = nil,
        filters: [HistoryFilter] = []
    ) async throws -> RepositorySnapshot {
        async let branchesOut = Git.run(Branches.args, in: repo)
        async let remotesOut = Git.run(Remotes.args, in: repo)
        async let tagsOut = TagCommand.list(in: repo)
        async let stashesOut = StashList.load(in: repo)
        let detectedInProgress = InProgressCommand.detect(in: repo)
        async let logOut = Git.run(
            Log.args(ref: ref, filters: filters, isInProgress: detectedInProgress != nil),
            in: repo
        )
        async let statusOut = Git.run(LocalChanges.args(), in: repo)
        async let rulesOut = IssueTracker.loadRules(in: repo)
        async let submodulesOut = Submodules.load(in: repo)
        async let worktreesOut = Worktrees.load(in: repo)
        async let gitFlowOut = GitFlowCommand.loadConfig(in: repo)

        let (branchText, remoteText, loadedTags, loadedStashes, logText, statusText) = try await (
            branchesOut,
            remotesOut,
            tagsOut,
            stashesOut,
            logOut,
            statusOut
        )
        let loadedRules = await rulesOut
        let loadedSubmodules = await submodulesOut
        let loadedWorktrees = await worktreesOut
        let loadedGitFlow = await gitFlowOut

        let commits = Log.parse(logText)
        let commitGraph = CommitGraph.generate(commits: commits)
        let here = (repo.path as NSString).resolvingSymlinksInPath
        let linkedWorktrees = loadedWorktrees.filter {
            !$0.isBare && ($0.path as NSString).resolvingSymlinksInPath != here
        }

        return RepositorySnapshot(
            branches: Branches.parse(branchText),
            remotes: Remotes.parse(remoteText),
            tags: loadedTags,
            stashes: loadedStashes,
            commits: commits,
            commitGraph: commitGraph,
            localChanges: LocalChanges.parse(statusText),
            issueTrackerRules: loadedRules,
            submodules: loadedSubmodules,
            worktrees: linkedWorktrees,
            inProgress: InProgressCommand.detect(in: repo),
            isLFSEnabled: LFSCommand.isEnabled(in: repo),
            gitFlow: loadedGitFlow,
            bisectState: BisectCommand.detect(in: repo)
        )
    }
}
