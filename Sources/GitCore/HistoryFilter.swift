import Foundation

public enum HistoryFilterType: String, Codable, Hashable, Sendable {
    case localBranch
    case localBranchFolder
    case remoteBranch
    case remoteBranchFolder
    case tag
}

public enum HistoryFilterMode: String, Codable, Hashable, Sendable {
    case none
    case included
    case excluded
}

/// History graph filter rule, mirroring `Models/HistoryFilter.cs` and `RepositoryUIStates.cs`.
public struct HistoryFilter: Identifiable, Codable, Hashable, Sendable {
    public let pattern: String
    public let type: HistoryFilterType
    public var mode: HistoryFilterMode

    public var id: String { "\(type.rawValue):\(pattern)" }

    public var displayName: String {
        switch type {
        case .localBranch, .localBranchFolder:
            return pattern.hasPrefix("refs/heads/") ? String(pattern.dropFirst(11)) : pattern
        case .remoteBranch, .remoteBranchFolder:
            return pattern.hasPrefix("refs/remotes/") ? String(pattern.dropFirst(13)) : pattern
        case .tag:
            return pattern
        }
    }

    public init(pattern: String, type: HistoryFilterType, mode: HistoryFilterMode) {
        self.pattern = pattern
        self.type = type
        self.mode = mode
    }

    /// Maps active filters to the same `git log` ref arguments as C# `RepositoryUIStates.cs`.
    public static func buildLogRefArgs(filters: [HistoryFilter], isInProgress: Bool = false) -> [String] {
        let active = filters.filter { $0.mode != .none }
        guard !active.isEmpty else {
            return ["--branches", "--remotes", "--tags", "HEAD"]
        }

        let included = active.filter { $0.mode == .included }
        if !included.isEmpty {
            var args: [String] = []
            for filter in included {
                switch filter.type {
                case .localBranch:
                    args.append(filter.pattern)
                case .localBranchFolder:
                    let short = filter.pattern.hasPrefix("refs/heads/") ? String(filter.pattern.dropFirst(11)) : filter.pattern
                    args.append("--branches=\(short)/*")
                case .remoteBranch:
                    args.append(filter.pattern)
                case .remoteBranchFolder:
                    let short = filter.pattern.hasPrefix("refs/remotes/") ? String(filter.pattern.dropFirst(13)) : filter.pattern
                    args.append("--remotes=\(short)/*")
                case .tag:
                    args.append("refs/tags/\(filter.pattern)")
                }
            }
            return args
        }

        var excludedBranches: [String] = []
        var excludedRemotes: [String] = []
        var excludedTags: [String] = []

        for filter in active where filter.mode == .excluded {
            switch filter.type {
            case .localBranch:
                let short = filter.pattern.hasPrefix("refs/heads/") ? String(filter.pattern.dropFirst(11)) : filter.pattern
                let fullRef = "refs/heads/\(short)"
                excludedBranches.append("--exclude=\(short)")
                excludedBranches.append("--decorate-refs-exclude=\(fullRef)")
            case .localBranchFolder:
                let short = filter.pattern.hasPrefix("refs/heads/") ? String(filter.pattern.dropFirst(11)) : filter.pattern
                let fullRef = "refs/heads/\(short)"
                excludedBranches.append("--exclude=\(short)/*")
                excludedBranches.append("--decorate-refs-exclude=\(fullRef)/*")
            case .remoteBranch:
                let short = filter.pattern.hasPrefix("refs/remotes/") ? String(filter.pattern.dropFirst(13)) : filter.pattern
                let fullRef = "refs/remotes/\(short)"
                excludedRemotes.append("--exclude=\(short)")
                excludedRemotes.append("--decorate-refs-exclude=\(fullRef)")
            case .remoteBranchFolder:
                let short = filter.pattern.hasPrefix("refs/remotes/") ? String(filter.pattern.dropFirst(13)) : filter.pattern
                let fullRef = "refs/remotes/\(short)"
                excludedRemotes.append("--exclude=\(short)/*")
                excludedRemotes.append("--decorate-refs-exclude=\(fullRef)/*")
            case .tag:
                excludedTags.append("--exclude=\(filter.pattern)")
                excludedTags.append("--decorate-refs-exclude=refs/tags/\(filter.pattern)")
            }
        }

        var args: [String] = []
        args.append(contentsOf: excludedBranches)
        args.append("--branches")
        if isInProgress {
            args.append("HEAD")
        }
        args.append(contentsOf: excludedRemotes)
        args.append("--exclude=origin/HEAD")
        args.append("--remotes")
        args.append(contentsOf: excludedTags)
        args.append("--tags")
        return args
    }
}

/// Keeps the active filters consistent, mirroring `RepositoryUIStates.cs` and `Repository.SetBranchFilterMode`.
extension [HistoryFilter] {
    /// The one mode all active filters share.
    public var mode: HistoryFilterMode { first?.mode ?? .none }

    /// Adds, changes or (with `.none`) removes one filter. Another mode replaces every filter. Returns false when nothing changed.
    @discardableResult
    public mutating func update(pattern: String, type: HistoryFilterType, mode: HistoryFilterMode) -> Bool {
        let isSame = { (filter: HistoryFilter) in filter.pattern == pattern && filter.type == type }
        if mode == .none {
            let before = count
            removeAll(where: isSame)
            return count != before
        }
        if contains(where: { $0.mode != mode }) { removeAll() }
        guard !contains(where: isSame) else { return false }
        append(HistoryFilter(pattern: pattern, type: type, mode: mode))
        return true
    }

    /// Sets the mode of a branch (and its `upstream`) or a branch folder, and drops the folder filters that overlap it.
    public mutating func setBranch(
        _ pattern: String,
        type: HistoryFilterType,
        upstream: String = "",
        mode: HistoryFilterMode
    ) {
        update(pattern: pattern, type: type, mode: mode)
        let folderType: HistoryFilterType
        switch type {
        case .localBranch:
            folderType = .localBranchFolder
            if !upstream.isEmpty { update(pattern: upstream, type: .remoteBranch, mode: mode) }
        case .remoteBranch:
            folderType = .remoteBranchFolder
        case .localBranchFolder, .remoteBranchFolder:
            folderType = type
            removeBranches(under: pattern)
        case .tag:
            return
        }
        var path = pattern[...]
        while let slash = path.lastIndex(of: "/") {
            path = path[..<slash]
            update(pattern: String(path), type: folderType, mode: .none)
        }
    }

    /// True when a folder filter above `path` already applies to it.
    public func coversWithFolder(_ path: String, type: HistoryFilterType) -> Bool {
        contains { $0.type == type && path.hasPrefix($0.pattern + "/") }
    }

    /// Follows a renamed local branch. Both names are full refs.
    public mutating func renameBranch(from old: String, to new: String) {
        guard let index = firstIndex(where: { $0.type == .localBranch && $0.pattern == old }) else { return }
        let mode = self[index].mode
        self[index] = HistoryFilter(pattern: new, type: .localBranch, mode: mode)
        // The new name may have had a filter left over from a deleted branch.
        var seen = Set<String>()
        self = filter { seen.insert($0.id).inserted }
    }

    /// Removes every branch and branch folder filter below `folder`.
    public mutating func removeBranches(under folder: String) {
        removeAll { $0.type != .tag && $0.pattern.hasPrefix(folder + "/") }
    }

    /// While filters include branches, the branch just checked out must be shown too.
    public mutating func includeCheckedOut(_ branch: Branch) {
        guard mode == .included, !coversWithFolder(branch.ref, type: .localBranchFolder) else { return }
        setBranch(branch.ref, type: .localBranch, upstream: branch.filterableUpstream, mode: .included)
    }
}

extension Branch {
    /// The upstream a filter on this branch also applies to; empty when there is none or it is gone.
    public var filterableUpstream: String { isUpstreamGone ? "" : upstream }
}

/// The refs that exist now, to tell which filters still match something.
public struct LiveRefs: Equatable, Sendable {
    private let branches: Set<String>
    private let tags: Set<String>

    public init(branches: [Branch], tags: [Tag]) {
        self.branches = Set(branches.map(\.ref))
        self.tags = Set(tags.map(\.name))
    }

    public func isValid(_ filter: HistoryFilter) -> Bool {
        switch filter.type {
        case .localBranch, .remoteBranch: branches.contains(filter.pattern)
        case .localBranchFolder, .remoteBranchFolder: branches.contains { $0.hasPrefix(filter.pattern + "/") }
        case .tag: tags.contains(filter.pattern)
        }
    }
}

/// Which commits History lists and in what order, mirroring `HistoryShowFlags` and `RepositoryUIStates.cs`.
public struct HistoryOptions: Codable, Hashable, Sendable {
    /// Shows `HEAD` and its upstream only. Filters are kept but not used while this is on.
    public var focusOnCurrentBranch = false
    public var topologicalOrder = false
    /// Commits only the reflog still reaches.
    public var showLostCommits = false
    public var firstParentOnly = false
    public var decoratedOnly = false

    public init() {}

    /// Focus lists the first parents of each commit only, so the graph must not draw the others.
    public var followsFirstParentOnly: Bool { firstParentOnly || focusOnCurrentBranch }

    var logArgs: [String] {
        var args = [topologicalOrder ? "--topo-order" : "--date-order"]
        if showLostCommits, !focusOnCurrentBranch { args.append("--reflog") }
        if followsFirstParentOnly { args.append("--first-parent") }
        if decoratedOnly || focusOnCurrentBranch { args.append("--simplify-by-decoration") }
        return args
    }

    /// Full ref of the current branch's upstream, like `QueryUpstreamOfCurrentBranch.cs`. Nil unless focused.
    func focusUpstream(in repo: URL) async -> String? {
        guard focusOnCurrentBranch,
              let out = try? await Git.run(["rev-parse", "--symbolic-full-name", "@{upstream}"], in: repo)
        else { return nil }
        let ref = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return ref.isEmpty ? nil : ref
    }
}
