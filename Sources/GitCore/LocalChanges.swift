import Foundation

public enum ChangeState: String, Hashable, Sendable {
    case none
    case modified
    case typeChanged
    case added
    case deleted
    case renamed
    case copied
    case untracked
    case conflicted

    public var badge: String {
        switch self {
        case .none: ""
        case .modified: "M"
        case .typeChanged: "T"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .untracked: "?"
        case .conflicted: "!"
        }
    }

    public var label: String {
        switch self {
        case .none: "Unknown"
        case .modified: "Modified"
        case .typeChanged: "Type Changed"
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .copied: "Copied"
        case .untracked: "Untracked"
        case .conflicted: "Conflict"
        }
    }
}

public enum ConflictReason: String, Hashable, Sendable {
    case none
    case bothDeleted
    case addedByUs
    case deletedByThem
    case addedByThem
    case deletedByUs
    case bothAdded
    case bothModified

    public var marker: String {
        switch self {
        case .none: ""
        case .bothDeleted: "DD"
        case .addedByUs: "AU"
        case .deletedByThem: "UD"
        case .addedByThem: "UA"
        case .deletedByUs: "DU"
        case .bothAdded: "AA"
        case .bothModified: "UU"
        }
    }

    /// A merge tool needs a file on both sides.
    public var canUseMergeTool: Bool {
        self == .bothAdded || self == .bothModified
    }

    public var description: String {
        switch self {
        case .none: ""
        case .bothDeleted: "Both deleted"
        case .addedByUs: "Added by us"
        case .deletedByThem: "Deleted by them"
        case .addedByThem: "Added by them"
        case .deletedByUs: "Deleted by us"
        case .bothAdded: "Both added"
        case .bothModified: "Both modified"
        }
    }
}

public struct LocalChange: Identifiable, Hashable, Sendable {
    public let index: ChangeState
    public let workTree: ChangeState
    public let path: String
    public let originalPath: String
    public let conflictReason: ConflictReason
    /// Set while amending: the staged side is compared with this commit (or the empty tree), not with HEAD.
    public let amendParent: String?

    public var id: String { path }
    public var isConflicted: Bool { workTree == .conflicted }
    public var isUnstaged: Bool { workTree != .none }
    public var isStaged: Bool { index != .none }
    /// Newest commit that has the file. While amending, HEAD may be the commit that deleted it.
    public var committedRevision: String { index == .deleted ? amendParent ?? "HEAD" : "HEAD" }

    public init(
        index: ChangeState,
        workTree: ChangeState,
        path: String,
        originalPath: String = "",
        conflictReason: ConflictReason = .none,
        amendParent: String? = nil
    ) {
        self.index = index
        self.workTree = workTree
        self.path = path
        self.originalPath = originalPath
        self.conflictReason = conflictReason
        self.amendParent = amendParent
    }
}

/// `git status --porcelain`, mirrors src/Commands/QueryLocalChanges.cs.
public enum LocalChanges {
    public static func args(includeUntracked: Bool = true, noOptionalLocks: Bool = true) -> [String] {
        var result: [String] = []
        if noOptionalLocks {
            result.append("--no-optional-locks")
        }
        if includeUntracked {
            result += [
                "-c", "core.untrackedCache=true",
                "-c", "status.showUntrackedFiles=all",
                "status", "-uall", "--ignore-submodules=dirty", "--porcelain",
            ]
        } else {
            result += ["status", "-uno", "--ignore-submodules=dirty", "--porcelain"]
        }
        return result
    }

    public static func parse(_ output: String) -> [LocalChange] {
        var changes: [LocalChange] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard line.count >= 4 else { continue }
            let idx2 = line.index(line.startIndex, offsetBy: 2)
            guard line[idx2] == " " else { continue }

            let code = String(line[..<idx2])
            let rawPath = String(line[line.index(after: idx2)...])
            guard !rawPath.isEmpty else { continue }

            guard let (indexState, workTreeState, conflict) = decodeStatus(code) else { continue }
            guard indexState != .none || workTreeState != .none else { continue }

            let (path, originalPath) = parsePaths(rawPath, index: indexState, workTree: workTreeState)
            changes.append(LocalChange(
                index: indexState,
                workTree: workTreeState,
                path: path,
                originalPath: originalPath,
                conflictReason: conflict
            ))
        }
        return changes
    }

    private static func decodeStatus(_ code: String) -> (ChangeState, ChangeState, ConflictReason)? {
        switch code {
        case " M": return (.none, .modified, .none)
        case " T": return (.none, .typeChanged, .none)
        case " A": return (.none, .added, .none)
        case " D": return (.none, .deleted, .none)
        case " R": return (.none, .renamed, .none)
        case " C": return (.none, .copied, .none)
        case "M ": return (.modified, .none, .none)
        case "MM": return (.modified, .modified, .none)
        case "MT": return (.modified, .typeChanged, .none)
        case "MD": return (.modified, .deleted, .none)
        case "T ": return (.typeChanged, .none, .none)
        case "TM": return (.typeChanged, .modified, .none)
        case "TT": return (.typeChanged, .typeChanged, .none)
        case "TD": return (.typeChanged, .deleted, .none)
        case "A ": return (.added, .none, .none)
        case "AM": return (.added, .modified, .none)
        case "AT": return (.added, .typeChanged, .none)
        case "AD": return (.added, .deleted, .none)
        case "D ": return (.deleted, .none, .none)
        case "R ": return (.renamed, .none, .none)
        case "RM": return (.renamed, .modified, .none)
        case "RT": return (.renamed, .typeChanged, .none)
        case "RD": return (.renamed, .deleted, .none)
        case "C ": return (.copied, .none, .none)
        case "CM": return (.copied, .modified, .none)
        case "CT": return (.copied, .typeChanged, .none)
        case "CD": return (.copied, .deleted, .none)
        case "DD": return (.none, .conflicted, .bothDeleted)
        case "AU": return (.none, .conflicted, .addedByUs)
        case "UD": return (.none, .conflicted, .deletedByThem)
        case "UA": return (.none, .conflicted, .addedByThem)
        case "DU": return (.none, .conflicted, .deletedByUs)
        case "AA": return (.none, .conflicted, .bothAdded)
        case "UU": return (.none, .conflicted, .bothModified)
        case "??": return (.none, .untracked, .none)
        default: return nil
        }
    }

    private static func parsePaths(_ rawPath: String, index: ChangeState, workTree: ChangeState) -> (String, String) {
        var path = rawPath
        var original = ""
        if index == .renamed || index == .copied || workTree == .renamed || workTree == .copied {
            if let range = rawPath.range(of: "\t") {
                original = String(rawPath[..<range.lowerBound])
                path = String(rawPath[range.upperBound...])
            } else if let range = rawPath.range(of: " -> ") {
                original = String(rawPath[..<range.lowerBound])
                path = String(rawPath[range.upperBound...])
            }
        }
        return (path.cUnquoted, original.cUnquoted)
    }
}
