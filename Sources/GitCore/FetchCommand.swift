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
        allRemotes: Bool = false,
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
        if allRemotes {
            result.append("--all")
        } else if let remote, !remote.isEmpty {
            result.append(remote)
        }
        return result
    }

    public static func fetch(
        remote: String?,
        allRemotes: Bool = false,
        prune: Bool = false,
        noTags: Bool = false,
        force: Bool = false,
        allowsPrompts: Bool = true,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        var env = allRemotes ? [:] : await RemoteCommand.sshEnvironment(for: remote, in: repo)
        if !allowsPrompts { env.merge(Git.noPrompts) { $1 } }
        try await Git.runStreaming(
            args(remote: remote, allRemotes: allRemotes, prune: prune, noTags: noTags, force: force),
            in: repo,
            extraEnv: env,
            onOutput: onOutput
        )
    }
}
