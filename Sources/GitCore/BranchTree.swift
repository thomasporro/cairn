import Foundation

/// Hierarchical sidebar tree node for local and remote branches (ported from `ViewModels/BranchTreeNode.cs`).
public struct BranchTreeNode: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case folder(count: Int)
        case remote(Remote, count: Int)
        case branch(Branch)
    }

    public let name: String
    public let path: String
    public let kind: Kind
    public let children: [BranchTreeNode]
    /// Precomputed O(1) flag: true if this node is the checked-out local branch or a folder containing it.
    public let containsCurrentBranch: Bool

    public init(name: String, path: String, kind: Kind, children: [BranchTreeNode]) {
        self.name = name
        self.path = path
        self.kind = kind
        self.children = children
        switch kind {
        case .branch(let b): self.containsCurrentBranch = b.isCurrent
        case .folder: self.containsCurrentBranch = children.contains(where: \.containsCurrentBranch)
        case .remote: self.containsCurrentBranch = false
        }
    }

    public var id: String { path }

    public var branch: Branch? {
        if case .branch(let b) = kind { return b }
        return nil
    }

    public var isFolderLike: Bool {
        switch kind {
        case .folder, .remote: true
        case .branch: false
        }
    }

    public var count: Int {
        switch kind {
        case .folder(let c), .remote(_, let c): c
        case .branch: 0
        }
    }
}

public enum BranchTree {
    public struct Result: Sendable {
        public let locals: [BranchTreeNode]
        public let remotes: [BranchTreeNode]
        public let autoExpandedPaths: Set<String>

        public init(locals: [BranchTreeNode], remotes: [BranchTreeNode], autoExpandedPaths: Set<String>) {
            self.locals = locals
            self.remotes = remotes
            self.autoExpandedPaths = autoExpandedPaths
        }
    }

    private final class MutableNode {
        let name: String
        let path: String
        var remote: Remote?
        var branch: Branch?
        var count = 0
        var children: [MutableNode] = []

        init(name: String, path: String, remote: Remote? = nil, branch: Branch? = nil) {
            self.name = name
            self.path = path
            self.remote = remote
            self.branch = branch
        }

        func freeze() -> BranchTreeNode {
            let sortedChildren = children.sorted { lhs, rhs in
                let lhsIsBranch = lhs.branch != nil
                let rhsIsBranch = rhs.branch != nil
                if lhsIsBranch != rhsIsBranch {
                    return !lhsIsBranch
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }.map { $0.freeze() }

            let kind: BranchTreeNode.Kind
            if let branch {
                kind = .branch(branch)
            } else if let remote {
                kind = .remote(remote, count: count)
            } else {
                kind = .folder(count: count)
            }

            return BranchTreeNode(name: name, path: path, kind: kind, children: sortedChildren)
        }
    }

    public static func build(branches: [Branch], remotes: [Remote]) -> Result {
        var localRoots: [MutableNode] = []
        var remoteRoots: [MutableNode] = []
        var foldersByPath: [String: MutableNode] = [:]
        var autoExpanded = Set<String>()

        for remote in remotes {
            let path = "refs/remotes/\(remote.name)"
            let node = MutableNode(name: remote.name, path: path, remote: remote)
            foldersByPath[path] = node
            remoteRoots.append(node)
        }

        func insertBranch(_ branch: Branch, displayName: String, prefix: String, into roots: inout [MutableNode]) {
            let parts = displayName.split(separator: "/").map(String.init)
            let fullPath = "\(prefix)/\(displayName)"

            guard parts.count > 1 else {
                roots.append(MutableNode(name: displayName, path: fullPath, branch: branch))
                return
            }

            var currentFolder: MutableNode?
            var accum = ""
            for folderName in parts.dropLast() {
                accum = accum.isEmpty ? folderName : "\(accum)/\(folderName)"
                let folderPath = "\(prefix)/\(accum)"
                if branch.isCurrent {
                    autoExpanded.insert(folderPath)
                }

                if let existing = foldersByPath[folderPath] {
                    existing.count += 1
                    currentFolder = existing
                } else {
                    let folder = MutableNode(name: folderName, path: folderPath)
                    folder.count = 1
                    foldersByPath[folderPath] = folder
                    if let parent = currentFolder {
                        parent.children.append(folder)
                    } else {
                        roots.append(folder)
                    }
                    currentFolder = folder
                }
            }

            let leaf = MutableNode(name: parts.last ?? displayName, path: fullPath, branch: branch)
            currentFolder?.children.append(leaf)
        }

        for branch in branches {
            if branch.isLocal {
                insertBranch(branch, displayName: branch.name, prefix: "refs/heads", into: &localRoots)
            } else if let pair = branch.remoteAndBranch {
                let remotePath = "refs/remotes/\(pair.remote)"
                if let remoteNode = foldersByPath[remotePath] {
                    remoteNode.count += 1
                    insertBranch(branch, displayName: pair.branch, prefix: remotePath, into: &remoteNode.children)
                } else {
                    let node = MutableNode(name: pair.remote, path: remotePath, remote: Remote(name: pair.remote, url: ""))
                    node.count = 1
                    foldersByPath[remotePath] = node
                    remoteRoots.append(node)
                    insertBranch(branch, displayName: pair.branch, prefix: remotePath, into: &node.children)
                }
            }
        }

        let sortedLocals = localRoots.sorted { lhs, rhs in
            let lhsIsBranch = lhs.branch != nil
            let rhsIsBranch = rhs.branch != nil
            if lhsIsBranch != rhsIsBranch {
                return !lhsIsBranch
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }.map { $0.freeze() }

        let sortedRemotes = remoteRoots.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.map { $0.freeze() }

        return Result(locals: sortedLocals, remotes: sortedRemotes, autoExpandedPaths: autoExpanded)
    }

    /// Recursively filters a branch tree by case-insensitive branch name, keeping
    /// only folders/remotes with matching descendants and updating their counts.
    public static func filter(_ nodes: [BranchTreeNode], query: String) -> [BranchTreeNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nodes }
        return nodes.compactMap { node in
            switch node.kind {
            case .branch(let branch):
                return branch.name.localizedCaseInsensitiveContains(trimmed) ? node : nil
            case .folder:
                let filtered = filter(node.children, query: trimmed)
                guard !filtered.isEmpty else { return nil }
                return BranchTreeNode(
                    name: node.name,
                    path: node.path,
                    kind: .folder(count: countBranches(in: filtered)),
                    children: filtered
                )
            case .remote(let remote, _):
                let filtered = filter(node.children, query: trimmed)
                guard !filtered.isEmpty else { return nil }
                return BranchTreeNode(
                    name: node.name,
                    path: node.path,
                    kind: .remote(remote, count: countBranches(in: filtered)),
                    children: filtered
                )
            }
        }
    }

    private static func countBranches(in nodes: [BranchTreeNode]) -> Int {
        nodes.reduce(0) { total, node in
            switch node.kind {
            case .branch: total + 1
            case .folder(let count), .remote(_, let count): total + count
            }
        }
    }
}

/// Persisted per-repository sidebar expand states and history filter preferences.
public struct RepoUIState: Codable, Equatable, Sendable {
    public var expandedNodes: Set<String>
    public var collapsedSections: Set<String>
    public var historyFilters: [HistoryFilter]
    public var historyOptions: HistoryOptions
    public var commitTemplates: [CommitTemplate]
    public var customActions: [CustomAction]
    /// Set when Fetch runs with these options instead of opening its sheet.
    public var savedFetch: FetchOptions?
    public var signsOffCommits: Bool
    public var skipsCommitHooks: Bool
    /// Newest first.
    public private(set) var recentCommitMessages: [String] = []
    /// The stash last put back with conflicts, while it is kept.
    public var stashConflict: StashConflictRecord?
    /// What the sidebar lists under Pull Requests.
    public var pullRequestFilter = PullRequestListFilter.open
    /// The last changed first.
    var viewedFiles: [ViewedFiles] = []
    var pendingReviews: [PendingReview] = []
    /// The one used last.
    public var pullRequestMergeMethod: String?
    /// Check Out made a worktree the last time.
    public var checksOutPullRequestsInWorktree = false
    /// The last changed first.
    var pullRequestDrafts: [SavedPullRequestDraft] = []

    public init(
        expandedNodes: Set<String> = [],
        collapsedSections: Set<String> = ["tags"],
        historyFilters: [HistoryFilter] = [],
        historyOptions: HistoryOptions = HistoryOptions(),
        commitTemplates: [CommitTemplate] = [],
        customActions: [CustomAction] = [],
        savedFetch: FetchOptions? = nil,
        signsOffCommits: Bool = false,
        skipsCommitHooks: Bool = false
    ) {
        self.expandedNodes = expandedNodes
        self.collapsedSections = collapsedSections
        self.historyFilters = historyFilters
        self.historyOptions = historyOptions
        self.commitTemplates = commitTemplates
        self.customActions = customActions
        self.savedFetch = savedFetch
        self.signsOffCommits = signsOffCommits
        self.skipsCommitHooks = skipsCommitHooks
    }

    /// Mirrors `RepositoryUIStates.AddRecentCommitMessage`.
    public mutating func addRecentCommitMessage(_ text: String) {
        let message = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        recentCommitMessages.removeAll { $0 == message }
        recentCommitMessages = Array(([message] + recentCommitMessages).prefix(10))
    }

    public mutating func clearRecentCommitMessages() {
        recentCommitMessages = []
    }

    /// Fields added later decode as empty so older files still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        expandedNodes = try c.decodeIfPresent(Set<String>.self, forKey: .expandedNodes) ?? []
        collapsedSections = try c.decodeIfPresent(Set<String>.self, forKey: .collapsedSections) ?? ["tags"]
        historyFilters = try c.decodeIfPresent([HistoryFilter].self, forKey: .historyFilters) ?? []
        historyOptions = try c.decodeIfPresent(HistoryOptions.self, forKey: .historyOptions) ?? HistoryOptions()
        commitTemplates = try c.decodeIfPresent([CommitTemplate].self, forKey: .commitTemplates) ?? []
        customActions = try c.decodeIfPresent([CustomAction].self, forKey: .customActions) ?? []
        savedFetch = try? c.decodeIfPresent(FetchOptions.self, forKey: .savedFetch)
        signsOffCommits = try c.decodeIfPresent(Bool.self, forKey: .signsOffCommits) ?? false
        skipsCommitHooks = try c.decodeIfPresent(Bool.self, forKey: .skipsCommitHooks) ?? false
        recentCommitMessages = try c.decodeIfPresent([String].self, forKey: .recentCommitMessages) ?? []
        stashConflict = try? c.decodeIfPresent(StashConflictRecord.self, forKey: .stashConflict)
        pullRequestFilter = (try? c.decodeIfPresent(PullRequestListFilter.self, forKey: .pullRequestFilter)) ?? .open
        viewedFiles = (try? c.decodeIfPresent([ViewedFiles].self, forKey: .viewedFiles)) ?? []
        pendingReviews = (try? c.decodeIfPresent([PendingReview].self, forKey: .pendingReviews)) ?? []
        pullRequestMergeMethod = try? c.decodeIfPresent(String.self, forKey: .pullRequestMergeMethod)
        checksOutPullRequestsInWorktree = (try? c.decodeIfPresent(Bool.self, forKey: .checksOutPullRequestsInWorktree)) ?? false
        pullRequestDrafts = (try? c.decodeIfPresent([SavedPullRequestDraft].self, forKey: .pullRequestDrafts)) ?? []
    }
}

public struct RepoUIStateStore: Sendable {
    public let fileURL: URL

    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Cairn", isDirectory: true)
            .appendingPathComponent("repo-ui-states.json")
    }

    public init(fileURL: URL = RepoUIStateStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public func load(for repoPath: String) -> RepoUIState {
        let key = RepositoryEntry.normalize(repoPath)
        return loadAll()[key] ?? RepoUIState()
    }

    public func save(_ state: RepoUIState, for repoPath: String) throws {
        let key = RepositoryEntry.normalize(repoPath)
        var all = loadAll()
        all[key] = state
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(all)
        try data.write(to: fileURL, options: .atomic)
    }

    private func loadAll() -> [String: RepoUIState] {
        loadJSONFile([String: RepoUIState].self, from: fileURL) ?? [:]
    }
}
