import Foundation

/// What the Fetch sheet asks for. Saved per repository when the user skips the sheet.
public struct FetchOptions: Codable, Equatable, Sendable {
    /// nil means all remotes.
    public var remote: String?
    public var prune: Bool
    public var noTags: Bool

    public init(remote: String? = nil, prune: Bool = false, noTags: Bool = false) {
        self.remote = remote
        self.prune = prune
        self.noTags = noTags
    }
}

/// Fetch command, mirrors src/Commands/Fetch.cs.
public enum FetchCommand {
    public static func args(
        remote: String?,
        prune: Bool = false,
        noTags: Bool = false,
        force: Bool = false
    ) -> [String] {
        var result = ["fetch", "--progress", "--verbose"]
        result.append(noTags ? "--no-tags" : "--tags")
        if prune {
            result.append("--prune")
        }
        if force {
            result.append("--force")
        }
        if let remote, !remote.isEmpty {
            result.append(remote)
        }
        return result
    }

    public static func fetch(
        remote: String?,
        prune: Bool = false,
        noTags: Bool = false,
        force: Bool = false,
        allowsPrompts: Bool = true,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        var env = await RemoteCommand.sshEnvironment(for: remote, in: repo)
        if !allowsPrompts { env.merge(Git.noPrompts) { $1 } }
        try await Git.runStreaming(
            args(remote: remote, prune: prune, noTags: noTags, force: force),
            in: repo,
            extraEnv: env,
            onOutput: onOutput
        )
    }

    /// `fetch <remote> <branch>:<local>`: updates a local branch that is not checked out from its upstream (C# `FetchInto`).
    public static func intoArgs(remote: String, remoteBranch: String, localBranch: String) -> [String] {
        ["fetch", "--progress", "--verbose", remote, "\(remoteBranch):\(localBranch)"]
    }

    public static func fetchInto(remote: String, remoteBranch: String, localBranch: String, in repo: URL) async throws {
        try await Git.runStreaming(
            intoArgs(remote: remote, remoteBranch: remoteBranch, localBranch: localBranch),
            in: repo,
            extraEnv: await RemoteCommand.sshEnvironment(for: remote, in: repo),
            onOutput: { _ in }
        )
    }

    /// Fetches one by one, so each remote uses its own SSH key and one that is offline does not stop the rest.
    public static func fetchAll(
        _ remotes: [Remote],
        prune: Bool = false,
        noTags: Bool = false,
        allowsPrompts: Bool = true,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        var failure: (any Error)?
        for remote in remotes {
            try Task.checkCancellation()
            do {
                try await fetch(
                    remote: remote.name, prune: prune, noTags: noTags, allowsPrompts: allowsPrompts,
                    in: repo, onOutput: onOutput
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
    }
}
