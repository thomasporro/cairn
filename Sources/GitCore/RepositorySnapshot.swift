import Foundation

/// A single consistent read of a repository's sidebar, history, working tree, and operation state.
public struct RepositorySnapshot: Sendable {
    public var branches: [Branch]
    public var remotes: [Remote]
    public var branchTree: BranchTree.Result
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
    public var signingConfig: CommitSigningConfig
    /// Current `HEAD` commit SHA, even when `HEAD` is detached or hidden by history filters.
    public var headSHA: String?

    public init(
        branches: [Branch] = [],
        remotes: [Remote] = [],
        branchTree: BranchTree.Result = BranchTree.Result(locals: [], remotes: [], autoExpandedPaths: []),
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
        bisectState: BisectState? = nil,
        signingConfig: CommitSigningConfig = .disabled,
        headSHA: String? = nil
    ) {
        self.branches = branches
        self.remotes = remotes
        self.branchTree = branchTree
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
        self.signingConfig = signingConfig
        self.headSHA = headSHA
    }

    /// Loads all repository sections concurrently and parses them off the main actor into one value.
    /// Without `includeLocalChanges`, `git status` is not run and `localChanges` is empty.
    public static func load(
        in repo: URL,
        ref: String? = nil,
        filters: [HistoryFilter] = [],
        options: HistoryOptions = HistoryOptions(),
        limit: Int = 2000,
        includeLocalChanges: Bool = true
    ) async throws -> RepositorySnapshot {
        let detectedInProgress = InProgressCommand.detect(in: repo)
        async let branchesOut = Git.run(Branches.args, in: repo)
        async let remotesOut = Git.run(Remotes.args, in: repo)
        async let skippedRemotesOut = RemoteCommand.skippingBackgroundFetch(in: repo)
        async let tagsOut = TagCommand.list(in: repo)
        async let stashesOut = StashList.load(in: repo)
        async let logOut = {
            let upstream = await options.focusUpstream(in: repo)
            return try await Git.run(
                Log.args(
                    ref: ref,
                    filters: filters,
                    options: options,
                    upstream: upstream,
                    isInProgress: detectedInProgress != nil,
                    limit: limit
                ),
                in: repo
            )
        }()
        async let statusOut = includeLocalChanges ? Git.run(LocalChanges.args(), in: repo) : ""
        async let rulesOut = IssueTracker.loadRules(in: repo)
        async let submodulesOut = Submodules.load(in: repo)
        async let worktreesOut = Worktrees.load(in: repo)
        async let gitFlowOut = GitFlowCommand.loadConfig(in: repo)
        async let signingConfigOut = CommitSignatureCommand.loadSigningConfig(in: repo)

        let (branchText, remoteText, loadedTags, loadedStashes, logText, statusText) = try await (
            branchesOut,
            remotesOut,
            tagsOut,
            stashesOut,
            logOut,
            statusOut
        )
        let skippedRemotes = await skippedRemotesOut
        let loadedRules = await rulesOut
        let loadedSubmodules = await submodulesOut
        let loadedWorktrees = await worktreesOut
        let loadedGitFlow = await gitFlowOut
        let loadedSigningConfig = await signingConfigOut

        // Parse git output, build the branch tree, and compute commit graph layout off the main actor.
        let initialCommits = await Task.detached(priority: .userInitiated) {
            Log.parse(logText)
        }.value

        var extraHeadAncestors: Set<String> = []
        if !initialCommits.isEmpty && !initialCommits.contains(where: \.isMerged) {
            let oldestTimestamp = Int(initialCommits.last?.date.timeIntervalSince1970 ?? 0)
            if let hashesRaw = try? await Git.run(
                Log.currentBranchHashesArgs(sinceTimestamp: oldestTimestamp),
                in: repo
            ) {
                extraHeadAncestors = Set(
                    hashesRaw.split(whereSeparator: \.isNewline).map(String.init)
                )
            }
        }

        let resolvedExtraHeadAncestors = extraHeadAncestors
        return await Task.detached(priority: .userInitiated) {
            let parsedBranches = Branches.parse(branchText)
            let parsedRemotes = Remotes.parse(remoteText).map { remote in
                var remote = remote
                remote.skipsBackgroundFetch = skippedRemotes.contains(remote.name)
                return remote
            }
            await SSHAlias.learn(parsedRemotes.flatMap { [$0.url, $0.pushURL].compactMap(\.self) })
            let branchTree = BranchTree.build(branches: parsedBranches, remotes: parsedRemotes)
            let commits = resolvedExtraHeadAncestors.isEmpty
                ? initialCommits
                : Log.markMerged(initialCommits, extraHeadAncestors: resolvedExtraHeadAncestors)
            let commitGraph = CommitGraph.generate(commits: commits, firstParentOnly: options.firstParentOnly)
            let localChanges = LocalChanges.parse(statusText)
            let here = (repo.path as NSString).resolvingSymlinksInPath
            let currentWorktreeHead = loadedWorktrees
                .first { ($0.path as NSString).resolvingSymlinksInPath == here }
                .flatMap { wt -> String? in
                    guard !wt.head.isEmpty, !wt.head.allSatisfy({ $0 == "0" }) else { return nil }
                    return wt.head
                }
            let headSHA = currentWorktreeHead ?? commits.first(where: \.isCurrentHead)?.id
            let linkedWorktrees = loadedWorktrees.filter {
                !$0.isBare && ($0.path as NSString).resolvingSymlinksInPath != here
            }

            return RepositorySnapshot(
                branches: parsedBranches,
                remotes: parsedRemotes,
                branchTree: branchTree,
                tags: loadedTags,
                stashes: loadedStashes,
                commits: commits,
                commitGraph: commitGraph,
                localChanges: localChanges,
                issueTrackerRules: loadedRules,
                submodules: loadedSubmodules,
                worktrees: linkedWorktrees,
                inProgress: detectedInProgress,
                isLFSEnabled: LFSCommand.isEnabled(in: repo),
                gitFlow: loadedGitFlow,
                bisectState: BisectCommand.detect(in: repo),
                signingConfig: loadedSigningConfig,
                headSHA: headSHA
            )
        }.value
    }

    /// Loads the next page of commits and recomputes the commit graph off the main actor.
    public static func loadMoreCommits(
        in repo: URL,
        ref: String? = nil,
        filters: [HistoryFilter] = [],
        options: HistoryOptions = HistoryOptions(),
        isInProgress: Bool = false,
        skip: Int,
        limit: Int = 2000,
        existingCommits: [Commit]
    ) async throws -> (commits: [Commit], graph: CommitGraph, loadedCount: Int) {
        let upstream = await options.focusUpstream(in: repo)
        let logText = try await Git.run(
            Log.args(
                ref: ref,
                filters: filters,
                options: options,
                upstream: upstream,
                isInProgress: isInProgress,
                limit: limit,
                skip: skip
            ),
            in: repo
        )
        return await Task.detached(priority: .userInitiated) {
            let nextPage = Log.parse(logText)
            guard !nextPage.isEmpty else {
                return (existingCommits, CommitGraph.generate(commits: existingCommits, firstParentOnly: options.firstParentOnly), 0)
            }
            var combined = existingCommits
            combined.reserveCapacity(existingCommits.count + nextPage.count)
            combined.append(contentsOf: nextPage)
            let merged = Log.markMerged(combined)
            let graph = CommitGraph.generate(commits: merged, firstParentOnly: options.firstParentOnly)
            return (merged, graph, nextPage.count)
        }.value
    }
}
