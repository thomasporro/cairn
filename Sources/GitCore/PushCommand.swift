import Foundation
import os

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
        forceIfIncludes: Bool = false,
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
            if forceIfIncludes { result.append("--force-if-includes") }
        }
        if noVerify {
            result.append("--no-verify")
        }
        result.append(remote)
        result.append("refs/heads/\(localBranch):refs/heads/\(remoteBranch)")
        return result
    }

    /// Pushes one commit and its ancestors to a remote branch (C# `Push(repo, revision, remote, remoteBranch, force)`).
    public static func revisionArgs(sha: String, remote: String, remoteBranch: String) -> [String] {
        ["push", "--progress", "--verbose", remote, "\(sha):refs/heads/\(remoteBranch)"]
    }

    public static func pushRevision(sha: String, remote: String, remoteBranch: String, in repo: URL) async throws {
        try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { env in
            try await Git.runStreaming(
                revisionArgs(sha: sha, remote: remote, remoteBranch: remoteBranch), in: repo, extraEnv: env, onOutput: { _ in }
            )
        }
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

    /// Whether `--force-if-includes` (git 2.30) can judge this push. A lease only compares with the
    /// remote-tracking branch, so a fetch in the background is enough to satisfy it; this option also wants
    /// that commit in the reflog of the local branch. It refuses every push when the remote-tracking branch has
    /// no reflog, as after a clone, but then no fetch has moved that branch either and the lease is enough.
    /// shortcut: git looks up the local branch by the remote's name, so a push to another name keeps
    /// only the lease. Compare the reflogs here if that is not enough.
    static func canForceIfIncludes(localBranch: String, remote: String, remoteBranch: String, in repo: URL) async -> Bool {
        guard localBranch == remoteBranch else { return false }
        let args = ["log", "--walk-reflogs", "--max-count=1", "--format=%H", "refs/remotes/\(remote)/\(remoteBranch)", "--"]
        return (try? await Git.run(args, in: repo))?.isEmpty == false
    }

    /// A line of git's report on a push, not one the server sent ("remote: …"). Tags are "[new tag]".
    static func reportsNewBranch(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("* [new branch]") }

    /// Returns whether the push created the branch on the remote.
    @discardableResult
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
    ) async throws -> Bool {
        var forceIfIncludes = false
        if forceWithLease {
            forceIfIncludes = await canForceIfIncludes(
                localBranch: localBranch, remote: remote, remoteBranch: remoteBranch, in: repo
            )
        }
        let args = args(
            localBranch: localBranch,
            remote: remote,
            remoteBranch: remoteBranch,
            withTags: withTags,
            checkSubmodules: checkSubmodules,
            setUpstream: setUpstream,
            forceWithLease: forceWithLease,
            forceIfIncludes: forceIfIncludes,
            noVerify: noVerify
        )
        let isNew = OSAllocatedUnfairLock(initialState: false)
        try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { env in
            try await Git.runStreaming(args, in: repo, extraEnv: env) { line in
                if reportsNewBranch(line) { isNew.withLock { $0 = true } }
                onOutput(line)
            }
        }
        return isNew.withLock { $0 }
    }
}
