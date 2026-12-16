import Foundation

/// Push command, mirrors src/Commands/Push.cs and ViewModels/Push.cs.
public enum PushCommand {
    public struct DefaultTarget: Equatable, Sendable {
        public let remote: String
        public let remoteBranch: String
        public let setUpstream: Bool
    }

    public static func args(
        localBranch: String,
        remote: String,
        remoteBranch: String,
        withTags: Bool = false,
        checkSubmodules: Bool = false,
        setUpstream: Bool = false,
        forceWithLease: Bool = false,
        noVerify: Bool = false
    ) -> [String] {
        var result = ["push", "--progress", "--verbose"]
        if withTags {
            result.append("--tags")
        }
        if checkSubmodules {
            result.append("--recurse-submodules=check")
        }
        if setUpstream {
            result.append("-u")
        }
        if forceWithLease {
            result.append("--force-with-lease")
        }
        if noVerify {
            result.append("--no-verify")
        }
        result.append(remote)
        result.append("refs/heads/\(localBranch):refs/heads/\(remoteBranch)")
        return result
    }

    public static func defaultTarget(for localBranch: Branch, remotes: [Remote]) -> DefaultTarget {
        if let upstream = localBranch.upstreamRemoteAndBranch,
           !localBranch.isUpstreamGone,
           remotes.contains(where: { $0.name == upstream.remote }) {
            return DefaultTarget(remote: upstream.remote, remoteBranch: upstream.branch, setUpstream: false)
        }
        let remote: String
        if remotes.contains(where: { $0.name == "origin" }) {
            remote = "origin"
        } else {
            remote = remotes.first?.name ?? "origin"
        }
        return DefaultTarget(remote: remote, remoteBranch: localBranch.name, setUpstream: true)
    }

    public static func isNonFastForwardRejection(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("non-fast-forward") ||
            lower.contains("[rejected]") ||
            lower.contains("fetch first") ||
            lower.contains("updates were rejected")
    }

    public static func push(
        localBranch: String,
        remote: String,
        remoteBranch: String,
        withTags: Bool = false,
        checkSubmodules: Bool = false,
        setUpstream: Bool = false,
        forceWithLease: Bool = false,
        noVerify: Bool = false,
        in repo: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        try await Git.runStreaming(
            args(
                localBranch: localBranch,
                remote: remote,
                remoteBranch: remoteBranch,
                withTags: withTags,
                checkSubmodules: checkSubmodules,
                setUpstream: setUpstream,
                forceWithLease: forceWithLease,
                noVerify: noVerify
            ),
            in: repo,
            extraEnv: await RemoteCommand.sshEnvironment(for: remote, in: repo),
            onOutput: onOutput
        )
    }
}
