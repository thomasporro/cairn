import Foundation

/// Merge modes matching `Models/MergeMode.cs`.
public enum MergeMode: String, CaseIterable, Identifiable, Sendable {
    case `default`
    case fastForward
    case noFastForward
    case squash
    case dontCommit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .default: "Default"
        case .fastForward: "Fast-forward"
        case .noFastForward: "No Fast-forward"
        case .squash: "Squash"
        case .dontCommit: "Don't commit"
        }
    }

    public var description: String {
        switch self {
        case .default: "Use git configuration"
        case .fastForward: "Refuse to merge when fast-forward is not possible"
        case .noFastForward: "Always create a merge commit"
        case .squash: "Squash commits into staged changes without committing"
        case .dontCommit: "Merge without creating a commit"
        }
    }

    public var gitArgs: [String] {
        switch self {
        case .default: []
        case .fastForward: ["--ff-only"]
        case .noFastForward: ["--no-ff"]
        case .squash: ["--squash"]
        case .dontCommit: ["--no-ff", "--no-commit"]
        }
    }
}

/// Strategies for merging several commits at once, matching `MergeStrategy.ForMultiple`.
public enum MergeStrategy: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case octopus
    case ours

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Default"
        case .octopus: "Octopus"
        case .ours: "Ours"
        }
    }

    public var description: String {
        switch self {
        case .automatic: "Let git choose the strategy"
        case .octopus: "Merge all of them in one commit"
        case .ours: "Record the merge without changing any file"
        }
    }
}

/// Git merge commands, mirroring `Commands/Merge.cs` and `ViewModels/Merge.cs`.
public enum MergeCommand {
    public static func args(source: String, mode: MergeMode, edit: Bool = false) -> [String] {
        var args = ["merge", "--progress", edit ? "--edit" : "--no-edit", source]
        args.append(contentsOf: mode.gitArgs)
        return args
    }

    public static func merge(source: String, mode: MergeMode, in repo: URL) async throws {
        _ = try await Git.run(args(source: source, mode: mode, edit: false), in: repo)
    }

    /// Mirrors the second constructor of `Commands/Merge.cs`.
    public static func args(sources: [String], strategy: MergeStrategy, commits: Bool) -> [String] {
        var args = ["merge", "--progress", "--no-edit"]
        if strategy != .automatic { args.append("--strategy=\(strategy.rawValue)") }
        if !commits { args.append("--no-commit") }
        return args + sources
    }

    /// A branch or tag on the commit makes a better merge message than its SHA.
    public static func sourceName(for commit: Commit, branches: [Branch], tags: [Tag]) -> String {
        let here = branches.filter { $0.head == commit.sha && !$0.name.hasSuffix("/HEAD") }
        return (here.first(where: \.isLocal) ?? here.first)?.name
            ?? tags.first { $0.sha == commit.sha }?.name
            ?? commit.sha
    }

    public static func isMergeInProgress(in repo: URL) -> Bool {
        InProgressCommand.hasStateFile("MERGE_HEAD", in: repo)
    }

    public static func readSquashMessage(in repo: URL) -> String? {
        let squashMsg = InProgressCommand.resolveGitDir(in: repo).appendingPathComponent("SQUASH_MSG")
        return try? String(contentsOf: squashMsg, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
