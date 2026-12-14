import Foundation

public enum DealWithLocalChanges: String, CaseIterable, Identifiable, Sendable {
    case stashAndReapply
    case discard
    case doNothing

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .stashAndReapply: "Stash and Reapply"
        case .discard: "Discard"
        case .doNothing: "Do Nothing"
        }
    }
}

/// Pull command, mirrors src/Commands/Pull.cs, ViewModels/Pull.cs and Commands/Stash.cs.
public enum PullCommand {
    public static func args(remote: String, remoteBranch: String?, useRebase: Bool) -> [String] {
        var result = [
            "pull",
            "--verbose",
            "--progress",
            "--rebase=\(useRebase ? "true" : "false")",
            remote,
        ]
        if let remoteBranch, !remoteBranch.isEmpty {
            result.append(remoteBranch)
        }
        return result
    }

    public static func stashPushArgs(message: String = "PULL_AUTO_STASH", includeUntracked: Bool = false) -> [String] {
        var result = ["stash", "push"]
        if includeUntracked {
            result.append("--include-untracked")
        }
        if !message.isEmpty {
            result += ["-m", message]
        }
        return result
    }

    public static let stashPopArgs = ["stash", "pop", "-q", "--index", "stash@{0}"]

    public static func pull(
        remote: String,
        remoteBranch: String?,
        useRebase: Bool,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        // Check tracked local changes (same as CountLocalChanges(repo, false) in C#).
        let trackedOut = try await Git.run(LocalChanges.args(includeUntracked: false), in: repo)
        let hasTrackedChanges = !LocalChanges.parse(trackedOut).isEmpty

        var needPopStash = false
        if hasTrackedChanges {
            switch localChangesAction {
            case .stashAndReapply:
                _ = try await Git.run(stashPushArgs(), in: repo)
                needPopStash = true
            case .discard:
                try await DiscardCommand.discardAll(includeModified: true, includeUntracked: false, includeIgnored: false, in: repo)
            case .doNothing:
                break
            }
        }

        try await Git.runStreaming(
            args(remote: remote, remoteBranch: remoteBranch, useRebase: useRebase),
            in: repo,
            onOutput: onOutput
        )

        if needPopStash {
            _ = try await Git.run(stashPopArgs, in: repo)
        }
    }
}
