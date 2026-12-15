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
