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

    public static func abort(in repo: URL) async throws {
        _ = try await Git.run(["merge", "--abort"], in: repo)
    }

    public static func isMergeInProgress(in repo: URL) -> Bool {
        let mergeHead = repo.appendingPathComponent(".git/MERGE_HEAD")
        return FileManager.default.fileExists(atPath: mergeHead.path)
    }

    public static func readSquashMessage(in repo: URL) -> String? {
        let squashMsg = repo.appendingPathComponent(".git/SQUASH_MSG")
        return try? String(contentsOf: squashMsg, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
