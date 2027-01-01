import Foundation

/// The pull requests of one repository on one host. Another host needs one more type like `GitHubPullRequests`,
/// its line in `PullRequests.provider` and `GitHostingProvider.hasPullRequests`.
public protocol PullRequestProvider: Sendable {
    /// The repository the pull requests go to.
    var context: GitHostingContext { get }
    /// False when only public data can be read.
    var hasAccount: Bool { get }

    /// The last updated first, at most 500. `state` is `open` (with drafts), `closed` (with merged) or nil for both.
    /// `since` leaves out what was last updated before it. Has `checks`, which `get` and `forBranch` leave to `checks(_:)`.
    func list(state: PullRequestListState?, filter: PullRequestFilter, since: Date?) async throws -> [PullRequest]
    /// The user's own login. Needs an account.
    func login() async throws -> String
    func get(_ number: Int) async throws -> PullRequest
    /// The open pull request from a branch of the source repository into `target`.
    func forBranch(_ branch: String, into target: String) async throws -> PullRequest?
    func choices() async throws -> PullRequestChoices
    /// Reviewers, assignees and labels are set by `update`, so that a wrong one does not hide that the pull request is there.
    func create(_ new: NewPullRequest) async throws -> PullRequest
    /// Several calls to the host: after an error a part can be saved, so get it again.
    func update(_ pullRequest: PullRequest, _ change: PullRequestChange) async throws -> PullRequest
    func close(_ number: Int) async throws
    func reopen(_ number: Int) async throws
    func checks(of pullRequest: PullRequest) async throws -> PullRequestChecks
    func timeline(_ number: Int) async throws -> [PullRequestEvent]
    /// nil when the host does not tell.
    func access(_ number: Int) async throws -> PullRequestAccess?
    /// Empty when the token may not read them.
    func issues(_ number: Int) async throws -> [PullRequestIssue]
    /// Only for hosts whose `GitHostingProvider.linksWorkItems` is true.
    func linkIssue(_ id: Int, to pullRequest: PullRequest) async throws
    func reviewThreads(_ number: Int) async throws -> [PullRequestThread]
    /// Throws `PartlySentReview` when only some comments were sent.
    func submitReview(_ review: PullRequestReview, on number: Int) async throws
    func addComment(_ body: String, on number: Int) async throws
    func reply(_ body: String, to thread: PullRequestThread) async throws
    func setResolved(_ isResolved: Bool, _ thread: PullRequestThread) async throws
    /// The host's own mark for a file the user has looked at.
    func setViewed(_ isViewed: Bool, _ path: String, on pullRequest: PullRequest) async throws
    func mergeOptions(_ number: Int) async throws -> PullRequestMergeOptions
    func merge(_ number: Int, _ merge: PullRequestMerge) async throws
    /// The host merges it when all rules are met. nil turns that off.
    func setAutoMerge(_ merge: PullRequestMerge?, on pullRequest: PullRequest) async throws
    /// Merges the target into the source branch on the host.
    func updateBranch(_ pullRequest: PullRequest) async throws
    /// In the repository of `context`, so never one of a fork.
    func deleteBranch(_ name: String) async throws
    /// The git ref to fetch, nil when the host has none.
    func refspec(_ pullRequest: PullRequest) -> String?
}

extension PullRequestProvider {
    public func linkIssue(_ id: Int, to pullRequest: PullRequest) async throws { throw PullRequestError.notFound }
}

extension GitHostingProvider {
    /// Cairn has pull requests for it.
    var hasPullRequests: Bool { self == .github || self == .azureDevOps }
    public var linksWorkItems: Bool { self == .azureDevOps }
    /// Azure DevOps has reviewers only.
    public var hasAssignees: Bool { self != .azureDevOps }
}

public enum PullRequestListState: String, Sendable { case open, closed }

public enum PullRequestError: Error, Equatable, LocalizedError, CustomStringConvertible, Sendable {
    /// Refused. The permission as the host names it, "" when it is not known to be one.
    case missingPermission(String, message: String)
    /// Also a private repository the account cannot see.
    case notFound
    case rateLimited(until: Date)
    /// It changed on the host meanwhile.
    case conflict(message: String)
    case validation(message: String)
    case offline
    /// The connection broke after a change was sent: it may have worked.
    case unconfirmed
    case server(status: Int)

    public var description: String {
        switch self {
        case .missingPermission(let name, let message):
            [name.isEmpty ? "The host refused the request." : "The access token lacks a permission: \(name).", message]
                .filter { !$0.isEmpty }.joined(separator: "\n")
        case .notFound: "It was not found, or this account can’t see it."
        case .rateLimited(let date): "The host allows no more requests until \(date.formatted(date: .omitted, time: .shortened))."
        case .conflict(let message), .validation(let message): message
        case .offline: "Cairn can’t reach the host."
        case .unconfirmed: "The host didn’t answer in time. Check whether it worked before you try again."
        case .server(let status): "The host answered with an error (HTTP \(status))."
        }
    }
    public var errorDescription: String? { description }
}

extension GitHostingContext {
    /// `owner/name`, as the host's API has it. On Azure DevOps with the project in the middle.
    var fullName: String? {
        guard let organization, let repository, !repository.isEmpty else { return nil }
        return [organization, project, repository].compactMap(\.self).joined(separator: "/")
    }

    /// The account to start from in the sheet for a new one.
    public var newAccount: HostingAccount {
        guard provider == .azureDevOps else { return HostingAccount(provider: provider, host: webServer) }
        return HostingAccount(provider: provider, host: HostingAccount.defaultHost(for: provider), organization: organization ?? "")
    }
}

public enum PullRequests {
    /// The remote with the source branches: the upstream of `branch`, else `origin`, else the first one on a known host.
    static func source(for branch: Branch?, in remotes: [Remote]) -> Remote? {
        let known = remotes.filter { $0.hostingContext != nil }
        // One checked out from a fork belongs to the repository it goes to.
        let own = branch.flatMap { $0.isFromPullRequest ? nil : $0.upstreamRemoteAndBranch?.remote }
        return [own, "origin"].compactMap { name in known.first { $0.name == name } }.first ?? known.first
    }

    /// The repository the pull requests go to, nil when it is on no host Cairn has pull requests for.
    public static func context(for branch: Branch?, remotes: [Remote]) -> GitHostingContext? {
        ends(for: branch, remotes: remotes)?.base
    }

    private static func ends(for branch: Branch?, remotes: [Remote]) -> (source: GitHostingContext, base: GitHostingContext)? {
        guard let ends = source(for: branch, in: remotes)?.pullRequestEnds(in: remotes), let source = ends.source.hostingContext,
              let base = ends.base.hostingContext, base.provider.hasPullRequests, base.fullName != nil else { return nil }
        return (source, base)
    }

    /// nil when `context` is. Signs in with the repository's account, as for fetch and push. Without `allowsPrompts` nobody is asked: it throws
    /// `AccountSignInError` when several accounts match or the Keychain is locked. Without an account it reads public data.
    public static func provider(
        for branch: Branch?, remotes: [Remote], allowsPrompts: Bool, in repo: URL,
        signIn: AccountSignIn? = .current, send: @escaping AccountConnectionTest.Send = AccountConnectionTest.send
    ) async throws -> (any PullRequestProvider)? {
        guard let ends = ends(for: branch, remotes: remotes) else { return nil }
        return try await provider(from: ends.source, to: ends.base, allowsPrompts: allowsPrompts, in: repo, signIn: signIn, send: send)
    }

    /// For a new pull request. The user asked for it, so it may ask which account to use.
    public static func provider(
        for route: PullRequestRoute, in repo: URL, signIn: AccountSignIn? = .current, send: @escaping AccountConnectionTest.Send = AccountConnectionTest.send
    ) async throws -> any PullRequestProvider {
        guard let provider = try await provider(from: route.source, to: route.context, allowsPrompts: true, in: repo, signIn: signIn, send: send) else {
            throw PullRequestError.notFound
        }
        return provider
    }

    private static func provider(
        from head: GitHostingContext, to context: GitHostingContext, allowsPrompts: Bool, in repo: URL, signIn: AccountSignIn?,
        send: @escaping AccountConnectionTest.Send
    ) async throws -> (any PullRequestProvider)? {
        guard let name = context.fullName else { return nil }
        var account: HostingAccount?, token = ""
        if let signIn, let session = try await RemoteCommand.session(
            for: [context.webURL.absoluteString], allowsPrompts: allowsPrompts, in: repo, signIn: signIn
        ), let found = session.accounts.values.first {
            account = found
            token = try signIn.store.loadToken(for: found) ?? ""
        }
        let client = PullRequestClient(
            host: context.webServer, account: account, token: token, send: send, provider: context.provider, organization: context.organization ?? ""
        )
        if !allowsPrompts, let account, AccountSignIn.isRefused(account, at: [client.api]) {
            throw AccountSignInError(reason: .rejected, account: account, host: context.webServer)
        }
        if context.provider == .azureDevOps { return AzureDevOpsPullRequests(context: context, source: head, client: client) }
        return GitHubPullRequests(context: context, source: head, repository: name, client: client)
    }
}
