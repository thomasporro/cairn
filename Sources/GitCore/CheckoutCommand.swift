import Foundation

/// Git checkout commands, mirroring `Commands/Checkout.cs` and `ViewModels/Checkout.cs`.
public enum CheckoutCommand {
    public static func branchArgs(branch: String, force: Bool) -> [String] {
        var args = ["checkout", "--progress"]
        if force {
            args.append("--force")
        }
        args.append(branch)
        return args
    }

    public static func createBranchArgs(
        branch: String,
        basedOn: String,
        force: Bool,
        allowOverwrite: Bool
    ) -> [String] {
        var args = ["checkout", "--progress"]
        if force {
            args.append("--force")
        }
        args.append(allowOverwrite ? "-B" : "-b")
        args.append(branch)
        args.append(basedOn)
        return args
    }

    public static func checkoutBranch(
        _ branchName: String,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL
    ) async throws {
        var needPopStash = false

        switch localChangesAction {
        case .doNothing:
            _ = try await Git.run(branchArgs(branch: branchName, force: false), in: repo)

        case .stashAndReapply:
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AUTO_STASH"], in: repo)
                needPopStash = true
            }
            do {
                _ = try await Git.run(branchArgs(branch: branchName, force: false), in: repo)
            } catch {
                if needPopStash {
                    _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
                }
                throw error
            }

        case .discard:
            _ = try await Git.run(branchArgs(branch: branchName, force: true), in: repo)
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    /// Creates a local branch from a remote branch, checks it out, and sets upstream tracking.
    public static func checkoutRemoteBranch(
        localName: String,
        remoteBranch: Branch,
        localChangesAction: DealWithLocalChanges = .doNothing,
        allowOverwrite: Bool = false,
        in repo: URL
    ) async throws {
        var needPopStash = false
        let force = localChangesAction == .discard

        if localChangesAction == .stashAndReapply {
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AUTO_STASH"], in: repo)
                needPopStash = true
            }
        }

        do {
            _ = try await Git.run(
                createBranchArgs(
                    branch: localName,
                    basedOn: remoteBranch.ref,
                    force: force,
                    allowOverwrite: allowOverwrite
                ),
                in: repo
            )
            _ = try await Git.run(["branch", localName, "-u", remoteBranch.ref], in: repo)
        } catch {
            if needPopStash {
                _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
            }
            throw error
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    /// Checks out `localBranch` and fast-forwards it to `target` (typically `remoteBranch.head`),
    /// preserving upstream tracking configuration (mirrors SourceGit's `CheckoutAndFastForward`).
    public static func checkoutAndFastForward(
        localBranch: String,
        target: String,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL
    ) async throws {
        var needPopStash = false
        let force = localChangesAction == .discard

        if localChangesAction == .stashAndReapply {
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AND_FASTFORWARD_AUTO_STASH"], in: repo)
                needPopStash = true
            }
        }

        do {
            _ = try await Git.run(
                createBranchArgs(
                    branch: localBranch,
                    basedOn: target,
                    force: force,
                    allowOverwrite: true
                ),
                in: repo
            )
        } catch {
            if needPopStash {
                _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
            }
            throw error
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    public static func detachedArgs(revision: String, force: Bool = false) -> [String] {
        var args = ["checkout"]
        if force {
            args.append("--force")
        }
        args.append(contentsOf: ["--detach", "--progress", revision])
        return args
    }

    public static func checkoutDetached(
        _ revision: String,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL
    ) async throws {
        var needPopStash = false
        let force = localChangesAction == .discard

        if localChangesAction == .stashAndReapply {
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AUTO_STASH"], in: repo)
                needPopStash = true
            }
        }

        do {
            _ = try await Git.run(detachedArgs(revision: revision, force: force), in: repo)
        } catch {
            if needPopStash {
                _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
            }
            throw error
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    public static func fileArgs(revision: String, path: String) -> [String] {
        [Staging.literal, "checkout", "--no-overlay", revision, "--", path]
    }

    public static func checkoutFile(_ path: String, at revision: String, in repo: URL) async throws {
        _ = try await Git.run(fileArgs(revision: revision, path: path), in: repo)
    }
}

/// Resolved target when moving HEAD from a commit row, ref badge, or remote branch
/// (mirrors SourceGit's `Histories.CheckoutBranchByDecoratorAsync`, `CheckoutBranchByCommitAsync`,
/// and `Repository.CheckoutBranchAsync`).
public enum CommitCheckoutTarget: Equatable, Sendable {
    case noAction
    case checkoutLocal(Branch)
    case checkoutAndFastForward(local: Branch, remote: Branch)
    case createFromRemote(Branch)
    case checkoutDetached(Commit)
}

public enum CommitCheckoutResolver {
    /// Resolves checking out a remote branch: if a local branch tracks it and is not ahead,
    /// fast-forwards if behind or switches directly if already up to date; otherwise creates a local branch.
    public static func resolve(remoteBranch: Branch, branches: [Branch]) -> CommitCheckoutTarget {
        if let local = branches.first(where: {
            $0.isLocal && !$0.upstream.isEmpty && $0.upstream == remoteBranch.ref && $0.ahead == 0
        }) {
            if local.behind > 0 {
                return .checkoutAndFastForward(local: local, remote: remoteBranch)
            }
            if !local.isCurrent {
                return .checkoutLocal(local)
            }
            return .noAction
        }
        return .createFromRemote(remoteBranch)
    }

    /// Resolves double-clicking a specific ref badge on a commit row.
    /// Returns `nil` for non-branch badges (tags, stashes) so the caller falls through to commit-level resolution.
    public static func resolve(
        badge: CommitRefBadge,
        on commit: Commit,
        branches: [Branch],
        isBisecting: Bool = false
    ) -> CommitCheckoutTarget? {
        if isBisecting {
            return commit.isCurrentHead ? .noAction : .checkoutDetached(commit)
        }

        switch badge.kind {
        case .head:
            return .noAction
        case .localBranch:
            guard let local = branches.first(where: { $0.isLocal && $0.name == badge.name }) else {
                return nil
            }
            return .checkoutLocal(local)
        case .remoteBranch:
            guard let remote = branches.first(where: { $0.isRemote && $0.name == badge.name }) else {
                return nil
            }
            return resolve(remoteBranch: remote, branches: branches)
        case .tag, .stash:
            return nil
        }
    }

    /// Resolves double-clicking a commit row in the history graph.
    public static func resolve(
        commit: Commit,
        branches: [Branch],
        classifier: CommitRefResolver,
        isBisecting: Bool = false
    ) -> CommitCheckoutTarget {
        if commit.isCurrentHead {
            return .noAction
        }
        if isBisecting {
            return .checkoutDetached(commit)
        }

        let orderedRefs = commit.refs
            .map { (name: $0, kind: classifier.kind(for: $0, isCommitHead: commit.isCurrentHead)) }
            .sorted { $0.kind < $1.kind }

        var firstRemoteBranch: Branch?
        for item in orderedRefs {
            switch item.kind {
            case .localBranch:
                if let local = branches.first(where: { $0.isLocal && $0.name == item.name }) {
                    return .checkoutLocal(local)
                }
            case .remoteBranch:
                guard let remote = branches.first(where: { $0.isRemote && $0.name == item.name }) else {
                    continue
                }
                if let local = branches.first(where: {
                    $0.isLocal && !$0.upstream.isEmpty && $0.upstream == remote.ref && $0.ahead == 0
                }) {
                    if local.behind > 0 {
                        return .checkoutAndFastForward(local: local, remote: remote)
                    }
                    if !local.isCurrent {
                        return .checkoutLocal(local)
                    }
                    return .noAction
                }
                if firstRemoteBranch == nil {
                    firstRemoteBranch = remote
                }
            case .head, .tag, .stash:
                continue
            }
        }

        if let remote = firstRemoteBranch {
            return .createFromRemote(remote)
        }
        return .checkoutDetached(commit)
    }
}

/// Formats the window subtitle describing the current `HEAD` (branch name, or detached tag / short SHA).
public enum HeadSubtitle {
    public static func format(
        currentBranch: String?,
        headSHA: String?,
        tags: [Tag] = []
    ) -> String {
        if let branch = currentBranch, !branch.isEmpty {
            return branch
        }
        guard let sha = headSHA, !sha.isEmpty, !sha.allSatisfy({ $0 == "0" }) else {
            return ""
        }
        let matchingTags = tags.filter { $0.sha == sha }
        if matchingTags.count == 1 {
            return "Detached · \(matchingTags[0].name)"
        }
        if matchingTags.count > 1 {
            return "Detached · \(matchingTags[0].name) (+\(matchingTags.count - 1))"
        }
        return "Detached · \(String(sha.prefix(7)))"
    }
}

/// User-facing presentation for a failed branch checkout that kept HEAD unchanged.
public struct CheckoutErrorPresentation: Equatable, Sendable {
    public let title: String
    public let message: String
    public let details: String?

    public init(title: String, message: String, details: String? = nil) {
        self.title = title
        self.message = message
        self.details = details
    }
}

/// Formats checkout failures into calm, actionable copy that confirms HEAD did not move.
public enum CheckoutErrorFormatter {
    public static func worktreeOccupied(
        branchName: String,
        worktreePath: String,
        currentBranch: String?,
        rawError: String? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) -> CheckoutErrorPresentation {
        let displayPath = abbreviatePath(worktreePath, homeDirectory: homeDirectory)
        let staying = stayingSentence(currentBranch: currentBranch)
        let trimmedDetails = rawError?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CheckoutErrorPresentation(
            title: "Unable to Checkout “\(branchName)”",
            message: "Already checked out in worktree \(displayPath). \(staying)",
            details: trimmedDetails?.isEmpty == true ? nil : trimmedDetails
        )
    }

    public static func format(
        branchName: String,
        currentBranch: String?,
        rawError: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> CheckoutErrorPresentation {
        let trimmed = rawError.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = "Unable to Checkout “\(branchName)”"
        let staying = stayingSentence(currentBranch: currentBranch)

        if let worktreePath = parseWorktreePath(from: trimmed) {
            return worktreeOccupied(
                branchName: branchName,
                worktreePath: worktreePath,
                currentBranch: currentBranch,
                rawError: trimmed,
                homeDirectory: homeDirectory
            )
        }

        let lowered = trimmed.lowercased()
        if lowered.contains("untracked working tree files would be overwritten by checkout") {
            return CheckoutErrorPresentation(
                title: title,
                message: "Untracked files would be overwritten. Move or remove them, then try again. \(staying)",
                details: trimmed
            )
        }

        if lowered.contains("local changes to the following files would be overwritten by checkout") {
            return CheckoutErrorPresentation(
                title: title,
                message: "Local changes would be overwritten. Commit, stash, or discard them, then try again. \(staying)",
                details: trimmed
            )
        }

        if lowered.contains("index.lock") || lowered.contains("another git process seems to be running") {
            return CheckoutErrorPresentation(
                title: title,
                message: "Another Git process is using this repository. Wait for it to finish, then try again. \(staying)",
                details: trimmed
            )
        }

        let summaryLine = firstMeaningfulLine(in: trimmed)
        let message: String
        if let summaryLine, !summaryLine.isEmpty {
            let punctuated = summaryLine.hasSuffix(".") ? summaryLine : "\(summaryLine)."
            message = "\(punctuated) \(staying)"
        } else {
            message = "Checkout did not complete. \(staying)"
        }

        let details: String? = (trimmed.isEmpty || trimmed == summaryLine) ? nil : trimmed
        return CheckoutErrorPresentation(title: title, message: message, details: details)
    }

    private static func stayingSentence(currentBranch: String?) -> String {
        if let currentBranch, !currentBranch.isEmpty {
            return "You are still on \(currentBranch)."
        }
        return "HEAD was not moved."
    }

    private static func parseWorktreePath(from errorText: String) -> String? {
        let markers = [
            "is already used by worktree at '",
            "is already checked out at '"
        ]
        for marker in markers {
            guard let startRange = errorText.range(of: marker) else { continue }
            let tail = errorText[startRange.upperBound...]
            if let endQuote = tail.firstIndex(of: "'") {
                let path = String(tail[..<endQuote])
                if !path.isEmpty {
                    return path
                }
            }
        }
        return nil
    }

    private static func firstMeaningfulLine(in text: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            for prefix in ["fatal: ", "error: "] {
                if line.hasPrefix(prefix) {
                    line = String(line.dropFirst(prefix.count))
                }
            }
            if !line.isEmpty {
                return line.prefix(1).uppercased() + line.dropFirst()
            }
        }
        return nil
    }

    private static func abbreviatePath(_ path: String, homeDirectory: String) -> String {
        guard !homeDirectory.isEmpty else { return path }
        let normalizedHome = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        if path == normalizedHome {
            return "~"
        }
        if path.hasPrefix(normalizedHome + "/") {
            return "~" + String(path.dropFirst(normalizedHome.count))
        }
        return path
    }
}
