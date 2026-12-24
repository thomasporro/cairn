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

    public static func pull(
        remote: String,
        remoteBranch: String?,
        useRebase: Bool,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        // Around everything: a cancelled question about the account must not discard changes first.
        try await RemoteCommand.signedIn(to: remote, in: repo) { env in
            if localChangesAction == .discard {
                try await DiscardCommand.discardAll(includeModified: true, includeUntracked: false, includeIgnored: false, in: repo)
            }
            try await StashCommand.withAutoStash("PULL_AUTO_STASH", enabled: localChangesAction == .stashAndReapply, in: repo) {
                try await Git.runStreaming(
                    args(remote: remote, remoteBranch: remoteBranch, useRebase: useRebase), in: repo, extraEnv: env, onOutput: onOutput
                )
            }
        }
    }
}
