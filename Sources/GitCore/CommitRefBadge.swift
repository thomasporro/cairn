import Foundation

/// Visual and sort classification for a Git ref badge on a commit.
/// Order matches SourceGit's `Models.DecoratorType` so HEAD and local branches
/// always precede remote branches and tags.
public enum CommitRefKind: Int, Hashable, Sendable, Comparable {
    case head = 0
    case localBranch = 1
    case remoteBranch = 2
    case tag = 3
    case stash = 4

    public static func < (lhs: CommitRefKind, rhs: CommitRefKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// A remote-tracking branch aggregated into a local branch badge on the same commit.
public struct AggregatedRemoteRef: Hashable, Sendable {
    /// Full remote ref name from git decorations (e.g. `"origin/main"` or `"upstream/feature/auth"`).
    public let fullName: String
    /// Remote name prefix before the first `/` (e.g. `"origin"`).
    public let remote: String
    /// Branch name on the remote after the first `/` (e.g. `"main"` or `"feature/auth"`).
    public let branch: String
    /// True when the remote branch name differs from the local branch name (explicit upstream tracking).
    public let differsFromLocalName: Bool
    /// Detected Git hosting provider for `remote` (GitHub, GitLab, Azure DevOps, etc.), if known.
    public let provider: GitHostingProvider?

    /// Text to show next to the remote icon when remote names are displayed.
    public var displayLabel: String {
        differsFromLocalName ? fullName : remote
    }

    public init(
        fullName: String,
        remote: String,
        branch: String,
        differsFromLocalName: Bool = false,
        provider: GitHostingProvider? = nil
    ) {
        self.fullName = fullName
        self.remote = remote
        self.branch = branch
        self.differsFromLocalName = differsFromLocalName
        self.provider = provider
    }
}

/// A rendered ref badge on a commit, optionally combining matching remote branches.
public struct CommitRefBadge: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let kind: CommitRefKind
    public let remotes: [AggregatedRemoteRef]
    public let hasSingleRemote: Bool
    /// Detected Git hosting provider when `kind == .remoteBranch`, if known.
    public let remoteProvider: GitHostingProvider?

    /// Tooltip and accessibility description including any aggregated remote refs.
    public var helpText: String {
        guard !remotes.isEmpty else { return name }
        let joined = remotes.map(\.fullName).joined(separator: ", ")
        return "\(name) (\(joined))"
    }

    public init(
        id: String? = nil,
        name: String,
        kind: CommitRefKind,
        remotes: [AggregatedRemoteRef] = [],
        hasSingleRemote: Bool = false,
        remoteProvider: GitHostingProvider? = nil
    ) {
        self.id = id ?? "\(kind.rawValue):\(name)"
        self.name = name
        self.kind = kind
        self.remotes = remotes
        self.hasSingleRemote = hasSingleRemote
        self.remoteProvider = remoteProvider
    }
}

/// Classifies commit decorations and optionally aggregates matching remote branches
/// into their local branch badge, mirroring SourceGit's `CommitRefsPresenter`.
/// A class for the reason `CommitGraph` is one: every History row holds it, with the name of every branch.
public final class CommitRefResolver: Sendable {
    public let currentBranchName: String?
    public let tagNames: Set<String>
    public let remoteBranchNames: Set<String>
    public let hasSingleRemote: Bool

    /// Maps local branch name -> explicit upstream `(remote, branch)` from `Branch.upstreamRemoteAndBranch`.
    private let upstreamByLocalBranch: [String: (remote: String, branch: String)]
    /// Maps remote name (e.g. `"origin"`) -> detected `GitHostingProvider`.
    private let providerByRemoteName: [String: GitHostingProvider]

    public init(
        branches: [Branch],
        tags: [Tag],
        remotes: [Remote] = [],
        remotesCount: Int? = nil
    ) {
        currentBranchName = branches.first(where: \.isCurrent)?.name
        tagNames = Set(tags.map(\.name))
        remoteBranchNames = Set(branches.filter(\.isRemote).map(\.name))

        if let remotesCount {
            hasSingleRemote = remotesCount == 1
        } else if !remotes.isEmpty {
            hasSingleRemote = remotes.count == 1
        } else {
            let distinctRemotes = Set(branches.compactMap { $0.remoteAndBranch?.remote })
            hasSingleRemote = distinctRemotes.count == 1
        }

        var upstreams: [String: (remote: String, branch: String)] = [:]
        for branch in branches where branch.isLocal {
            if let pair = branch.upstreamRemoteAndBranch {
                upstreams[branch.name] = pair
            }
        }
        upstreamByLocalBranch = upstreams

        var providers: [String: GitHostingProvider] = [:]
        for remote in remotes {
            if let provider = remote.hostingContext?.provider {
                providers[remote.name] = provider
            }
        }
        providerByRemoteName = providers
    }

    public func provider(forRemote remoteName: String) -> GitHostingProvider? {
        providerByRemoteName[remoteName]
    }

    public func kind(for ref: String, isCommitHead: Bool) -> CommitRefKind {
        if ref == "HEAD" || (isCommitHead && ref == currentBranchName) {
            return .head
        }
        if ref.hasPrefix("stash@") || ref == "refs/stash" {
            return .stash
        }
        if tagNames.contains(ref) {
            return .tag
        }
        if remoteBranchNames.contains(ref) {
            return .remoteBranch
        }
        return .localBranch
    }

    /// Resolves raw commit `refs` into ordered `CommitRefBadge` items.
    ///
    /// When `compact` is `true`, remote branches on the same commit are folded into a
    /// matching local branch badge (HEAD or local) when either:
    /// 1. The remote branch name after `<remote>/` equals the local branch name (SourceGit rule), or
    /// 2. The local branch explicitly tracks that remote branch as its upstream.
    public func badges(for refs: [String], isCommitHead: Bool, compact: Bool = true) -> [CommitRefBadge] {
        guard !refs.isEmpty else { return [] }

        let classified: [(name: String, kind: CommitRefKind)] = refs
            .map { ($0, kind(for: $0, isCommitHead: isCommitHead)) }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind {
                    return lhs.kind < rhs.kind
                }
                return false
            }

        guard compact else {
            return classified.map { item in
                CommitRefBadge(
                    name: item.name,
                    kind: item.kind,
                    remotes: [],
                    hasSingleRemote: hasSingleRemote,
                    remoteProvider: remoteProvider(for: item)
                )
            }
        }

        var consumed = Set<Int>()
        var result: [CommitRefBadge] = []
        result.reserveCapacity(classified.count)

        for i in classified.indices {
            if consumed.contains(i) { continue }
            let current = classified[i]

            let canAggregate = (current.kind == .head || current.kind == .localBranch) && current.name != "HEAD"
            guard canAggregate else {
                result.append(CommitRefBadge(
                    name: current.name,
                    kind: current.kind,
                    remotes: [],
                    hasSingleRemote: hasSingleRemote,
                    remoteProvider: remoteProvider(for: current)
                ))
                continue
            }

            let explicitUpstream = upstreamByLocalBranch[current.name]
            var matchedRemotes: [AggregatedRemoteRef] = []

            for j in classified.indices where j != i && !consumed.contains(j) {
                let candidate = classified[j]
                guard candidate.kind == .remoteBranch else { continue }
                guard let (remote, remoteBranch) = splitRemoteRef(candidate.name) else { continue }

                let matchesByName = remoteBranch == current.name
                let matchesByUpstream = explicitUpstream.map { $0.remote == remote && $0.branch == remoteBranch } ?? false

                if matchesByName || matchesByUpstream {
                    matchedRemotes.append(AggregatedRemoteRef(
                        fullName: candidate.name,
                        remote: remote,
                        branch: remoteBranch,
                        differsFromLocalName: !matchesByName,
                        provider: providerByRemoteName[remote]
                    ))
                    consumed.insert(j)
                }
            }

            result.append(CommitRefBadge(
                name: current.name,
                kind: current.kind,
                remotes: matchedRemotes,
                hasSingleRemote: hasSingleRemote
            ))
        }

        return result
    }

    private func remoteProvider(for item: (name: String, kind: CommitRefKind)) -> GitHostingProvider? {
        guard item.kind == .remoteBranch, let (remote, _) = splitRemoteRef(item.name) else {
            return nil
        }
        return providerByRemoteName[remote]
    }

    private func splitRemoteRef(_ ref: String) -> (remote: String, branch: String)? {
        guard let slash = ref.firstIndex(of: "/") else { return nil }
        let remote = ref[..<slash]
        let branchStart = ref.index(after: slash)
        guard !remote.isEmpty, branchStart < ref.endIndex else { return nil }
        return (String(remote), String(ref[branchStart...]))
    }
}
