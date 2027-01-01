import Foundation

/// How to get a pull request into a local branch. `prepare` fetches it and moves nothing of the user's; `run` checks it out.
public struct PullRequestCheckout: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        /// A remote that has the source branch.
        case remote(String)
        /// The fork, which `run` adds as a remote.
        case newRemote(String, url: String)
        /// The commits only: nothing can be pushed back.
        case copy(CopyReason)
    }

    public enum CopyReason: Sendable {
        case closed, authorDisallows, noAccess, forkIsGone

        public var text: String {
            switch self {
            case .closed: "It is already merged or closed, so you can’t push to it."
            case .authorDisallows: "The author does not allow edits. You can build and test it here, but not push to it."
            case .noAccess: "Your account can’t push to this repository. You can build and test it here, but not push to it."
            case .forkIsGone: "Cairn can’t find the fork it comes from. You can build and test it here, but not push to it."
            }
        }
    }

    public let place: Place
    /// The source branch on the host.
    public let source: String
    public let localName: String
    /// The commit to check out.
    public let target: String
    /// The local branch is there already, with this many commits that the pull request does not have, and without this many that it has.
    public let existing: Existing?

    public struct Existing: Equatable, Sendable {
        public let ahead: Int
        public let behind: Int
        let hasUpstream: Bool
    }

    /// Commits on both sides: the user decides which ones stay.
    public var isDiverged: Bool { existing.map { $0.ahead > 0 && $0.behind > 0 } ?? false }

    /// Something to tell or to ask before it is checked out.
    public var needsSheet: Bool {
        if isDiverged { return true }
        return switch place {
        case .remote: false
        case .newRemote: true
        case .copy(let reason): existing == nil && reason != .closed
        }
    }

    // MARK: Prepare

    /// `base` is the remote with the pull request, `refspec` the host's ref for it.
    public static func prepare(
        _ item: PullRequest, access: PullRequestAccess?, refspec: String, base: Remote, remotes: [Remote], branches: [Branch], in repo: URL,
        fetch: PullRequestChanges.Fetch = PullRequestChanges.fetch
    ) async throws -> PullRequestCheckout {
        // The name comes from the host and goes into refspecs.
        guard RefName.isValidBranchName(item.source.name) else { throw PullRequestError.validation(message: "Git can’t use the branch name “\(item.source.name)”.") }
        let place = place(of: item, access: access, base: base, remotes: remotes)
        let from: String, ref: String, remote: String
        if case .remote(let name) = place {
            (from, ref, remote) = ("refs/heads/\(item.source.name)", "refs/remotes/\(name)/\(item.source.name)", name)
        } else {
            (from, ref, remote) = (refspec, "refs/cairn/pr/\(item.number)/head", base.name)
        }
        try await fetch(remote, ["+\(from):\(ref)"], true, repo)
        let target = try await Git.run(["rev-parse", "--verify", "\(ref)^{commit}"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

        let isOwnBranch = place == .remote(base.name)
        let name = isOwnBranch ? item.source.name : item.copyName
        let locals = branches.filter(\.isLocal)
        let tracking = locals.filter { $0.upstream == ref }
        let local = tracking.first { $0.name == name } ?? tracking.first ?? locals.first { $0.name == name }
        var existing: Existing?
        if let local {
            let counts = try await Git.run(["rev-list", "--left-right", "--count", "refs/heads/\(local.name)...\(target)"], in: repo)
                .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            guard counts.count == 2 else { throw PullRequestError.notFound }
            existing = Existing(ahead: counts[0], behind: counts[1], hasUpstream: !local.upstream.isEmpty)
        }
        return PullRequestCheckout(place: place, source: item.source.name, localName: local?.name ?? name, target: target, existing: existing)
    }

    static func place(of item: PullRequest, access: PullRequestAccess?, base: Remote, remotes: [Remote]) -> Place {
        guard item.state == .open || item.state == .draft else { return .copy(.closed) }
        guard item.isFromFork else { return .remote(base.name) }
        guard let repository = item.source.repository, let context = base.hostingContext else { return .copy(.forkIsGone) }
        if let remote = remotes.first(where: {
            guard let own = $0.hostingContext else { return false }
            return own.webServer == context.webServer && own.fullName?.lowercased() == repository.lowercased()
        }) { return .remote(remote.name) }
        let owner = repository.prefix { $0 != "/" }
        if access?.login.lowercased() != owner.lowercased() {
            if !item.allowsEdits { return .copy(.authorDisallows) }
            if access?.canMerge == false { return .copy(.noAccess) }
        }
        guard let url = forkURL(repository, like: base) else { return .copy(.forkIsGone) }
        let taken = Set(remotes.map { $0.name.lowercased() })
        // On Azure DevOps the owner is the organization, the same for every fork.
        let first = context.provider == .azureDevOps ? repository.split(separator: "/").last.map(String.init) ?? "" : "\(owner)"
        let names = [first, repository.replacingOccurrences(of: "/", with: "-")] + (2...99).map { "\(owner)-\($0)" }
        guard let name = names.first(where: { RemoteCommand.isValidName($0) && !taken.contains($0.lowercased()) }) else { return .copy(.forkIsGone) }
        return .newRemote(name, url: url)
    }

    /// The same address with another repository, so that SSH stays SSH. A password in it is not copied.
    static func forkURL(_ repository: String, like base: Remote) -> String? {
        if base.hostingContext?.provider == .azureDevOps { return azureForkURL(repository, like: base) }
        guard let name = base.hostingContext?.fullName, let range = base.url.range(of: name, options: [.caseInsensitive, .backwards]) else { return nil }
        let url = base.url.replacingCharacters(in: range, with: repository)
        guard var parts = URLComponents(string: url), ["http", "https"].contains(parts.scheme?.lowercased()) else { return url }
        (parts.user, parts.password) = (nil, nil)
        return parts.string
    }

    /// `https://<server>/<organization>/<project>/_git/<name>`, and for SSH `…:v3/<organization>/<project>/<name>`.
    private static func azureForkURL(_ repository: String, like base: Remote) -> String? {
        let parts = repository.split(separator: "/").compactMap { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) }
        guard parts.count == 3, let context = base.hostingContext else { return nil }
        if let version = base.url.range(of: "v3/"), !base.url.lowercased().hasPrefix("http") {
            return base.url[..<version.upperBound] + parts.joined(separator: "/")
        }
        return "https://\(context.webServer)/\(context.webHost.hasSuffix(".visualstudio.com") ? "" : "\(parts[0])/")\(parts[1])/_git/\(parts[2])"
    }

    // MARK: Run

    /// `overwrites` gives a diverged branch the commits of the pull request; else it is checked out as it is.
    /// With `worktree`, a new folder, nothing changes in this one.
    public func run(
        overwrites: Bool = false, worktree: String? = nil, localChanges: DealWithLocalChanges = .doNothing, in repo: URL,
        fetch: PullRequestChanges.Fetch = PullRequestChanges.fetch
    ) async throws {
        let remote = try await connect(in: repo, fetch: fetch)
        let moves = existing.map { $0.behind > 0 && ($0.ahead == 0 || overwrites) } ?? true
        let upstream = existing == nil || existing?.hasUpstream == false || (isDiverged && overwrites) ? remote.map { "refs/remotes/\($0)/\(source)" } : nil
        func setUpstream() async throws {
            if let upstream { _ = try await Git.run(["branch", "-u", upstream, localName], in: repo) }
        }
        if let worktree {
            // Not `worktree add -B`: this one is kept in Recover Lost Work.
            if existing != nil, moves { _ = try await Git.run(BranchCommand.createArgs(name: localName, basedOn: target, force: true), in: repo) }
            _ = try await Git.run(["worktree", "add"] + (existing == nil ? ["-b", localName, worktree, target] : [worktree, localName]), in: repo)
            return try await setUpstream()
        }
        try await StashCommand.withAutoStash("CHECKOUT_AUTO_STASH", enabled: localChanges == .stashAndReapply, in: repo) {
            let force = localChanges == .discard
            _ = try await Git.run(
                moves ? CheckoutCommand.createBranchArgs(branch: localName, basedOn: target, force: force, allowOverwrite: existing != nil)
                    : CheckoutCommand.branchArgs(branch: localName, force: force),
                in: repo
            )
            try await setUpstream()
        }
    }

    /// The remote to track. nil for a copy.
    private func connect(in repo: URL, fetch: PullRequestChanges.Fetch) async throws -> String? {
        switch place {
        case .copy: return nil
        case .remote(let name):
            // A clone of one branch does not fetch the others, and git then refuses to track them.
            let specs = try await Git.run(["config", "--get-all", "remote.\(name).fetch"], in: repo).gitLines().map(String.init)
            if !specs.contains(where: { Self.fetches($0, source) }) {
                _ = try await Git.run(["config", "--add", "remote.\(name).fetch", "+refs/heads/\(source):refs/remotes/\(name)/\(source)"], in: repo)
            }
            return name
        case .newRemote(let name, let url):
            // From a first try whose checkout did not work.
            let added = try? await Git.run(["config", "--get", "remote.\(name).url"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
            if added == url { return name }
            _ = try await Git.run(RemoteCommand.addArgs(name: name, url: url), in: repo)
            do {
                // Only this branch of the fork. The `*` keeps later fetches working when the branch is deleted.
                let spec = "+refs/heads/\(source)*:refs/remotes/\(name)/\(source)*"
                _ = try await Git.run(["config", "remote.\(name).fetch", spec], in: repo)
                try await fetch(name, ["+refs/heads/\(source):refs/remotes/\(name)/\(source)"], true, repo)
            } catch {
                // It was not there before.
                _ = try? await Git.run(RemoteCommand.deleteArgs(name: name), in: repo)
                throw error
            }
            return name
        }
    }

    static func fetches(_ spec: String, _ branch: String) -> Bool {
        let source = spec.drop { $0 == "+" }.prefix { $0 != ":" }, ref = "refs/heads/\(branch)"
        guard let star = source.firstIndex(of: "*") else { return source == ref }
        return ref.hasPrefix(source[..<star]) && ref.hasSuffix(source[source.index(after: star)...])
    }

    // MARK: Conflicts

    /// Merges the newest target of the pull request into the current branch. Throws when there are conflicts, as git does.
    public static func mergeTarget(
        _ target: String, from remote: String, in repo: URL, fetch: PullRequestChanges.Fetch = PullRequestChanges.fetch
    ) async throws {
        try await fetch(remote, ["+refs/heads/\(target):refs/remotes/\(remote)/\(target)"], true, repo)
        try await MergeCommand.merge(source: "\(remote)/\(target)", mode: .default, in: repo)
    }
}

extension Branch {
    /// Named as `PullRequest.copyName` does it.
    var isFromPullRequest: Bool {
        guard isLocal, let source = upstreamRemoteAndBranch?.branch, name.hasPrefix("pr/"), name.hasSuffix("-\(source)") else { return false }
        let number = name.dropFirst(3).dropLast(source.count + 1)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }
}

extension PullRequest {
    /// The local branch of one from a fork, whose own name can be `main`.
    var copyName: String { "pr/\(number)-\(source.name)" }

    /// This branch has the commits of a fork and nowhere to push them.
    public func isCopy(_ branch: GitCore.Branch) -> Bool { isFromFork && branch.isLocal && branch.upstream.isEmpty && branch.name == copyName }
}
