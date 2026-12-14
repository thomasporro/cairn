import Foundation

public enum StashAfterMode: String, CaseIterable, Identifiable, Sendable {
    case discard
    case keepIndex
    case keepAll

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .discard: "Discard changes"
        case .keepIndex: "Keep staged"
        case .keepAll: "Keep all"
        }
    }

    public var subtitle: String {
        switch self {
        case .discard: "Clean working tree after stashing"
        case .keepIndex: "Keep staged changes (--keep-index)"
        case .keepAll: "Keep staged and unstaged changes"
        }
    }
}

/// Stash commands, mirrors src/Commands/Stash.cs and src/ViewModels/StashChanges.cs.
public enum StashCommand {
    public static func pushArgs(
        message: String = "",
        includeUntracked: Bool = true,
        keepIndex: Bool = false
    ) -> [String] {
        var args = ["stash", "push"]
        if includeUntracked { args.append("--include-untracked") }
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        return args
    }

    public static func pushOnlyStagedArgs(
        message: String = "",
        keepIndex: Bool = false
    ) -> [String] {
        var args = ["stash", "push", "--staged"]
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        return args
    }

    public static func pushPathsArgs(
        message: String = "",
        paths: [String],
        keepIndex: Bool = false
    ) -> [String] {
        var args = ["stash", "push", "--include-untracked"]
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        args.append("--")
        args.append(contentsOf: paths)
        return args
    }

    public static func applyArgs(name: String, restoreIndex: Bool = true) -> [String] {
        var args = ["stash", "apply", "-q"]
        if restoreIndex { args.append("--index") }
        args.append(name)
        return args
    }

    public static func popArgs(name: String) -> [String] {
        ["stash", "pop", "-q", "--index", name]
    }

    public static func dropArgs(name: String) -> [String] {
        ["stash", "drop", "-q", name]
    }

    public static func branchArgs(name: String, branch: String) -> [String] {
        ["stash", "branch", branch, name]
    }

    public static func clearArgs() -> [String] {
        ["stash", "clear"]
    }

    public static func push(
        message: String,
        includeUntracked: Bool,
        onlyStaged: Bool,
        afterMode: StashAfterMode,
        selectedPaths: [String]? = nil,
        in repo: URL
    ) async throws {
        let keepIndex = afterMode == .keepIndex
        if let paths = selectedPaths, !paths.isEmpty {
            _ = try await Git.run(pushPathsArgs(message: message, paths: paths, keepIndex: keepIndex), in: repo)
        } else if onlyStaged {
            _ = try await Git.run(pushOnlyStagedArgs(message: message, keepIndex: keepIndex), in: repo)
        } else {
            _ = try await Git.run(pushArgs(message: message, includeUntracked: includeUntracked, keepIndex: keepIndex), in: repo)
        }

        if afterMode == .keepAll {
            _ = try await Git.run(applyArgs(name: "stash@{0}", restoreIndex: true), in: repo)
        }
    }

    public static func apply(name: String, restoreIndex: Bool = true, in repo: URL) async throws {
        _ = try await Git.run(applyArgs(name: name, restoreIndex: restoreIndex), in: repo)
    }

    public static func pop(name: String, in repo: URL) async throws {
        _ = try await Git.run(popArgs(name: name), in: repo)
    }

    public static func drop(name: String, in repo: URL) async throws {
        _ = try await Git.run(dropArgs(name: name), in: repo)
    }

    public static func createBranch(from name: String, branch: String, in repo: URL) async throws {
        _ = try await Git.run(branchArgs(name: name, branch: branch), in: repo)
    }

    public static func clear(in repo: URL) async throws {
        _ = try await Git.run(clearArgs(), in: repo)
    }
}
