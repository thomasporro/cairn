import Foundation

/// The pull requests of one repository on one host. Another host needs one more type like `GitHubPullRequests`
/// and its line in `PullRequests.provider`.
public protocol PullRequestProvider: Sendable {
    /// The repository the pull requests go to.
    var context: GitHostingContext { get }
    /// False when only public data can be read.
    var hasAccount: Bool { get }

    /// The last updated first, at most 500. `state` is `open` (with drafts), `closed` (with merged) or nil for both.
    func list(state: PullRequestListState?, filter: PullRequestFilter) async throws -> [PullRequest]
    func get(_ number: Int) async throws -> PullRequest
    /// The open pull request from a branch of the source repository.
    func forBranch(_ branch: String) async throws -> PullRequest?
    /// Reviewers and labels are set by `update`, so that a wrong one does not hide that the pull request is there.
    func create(_ new: NewPullRequest) async throws -> PullRequest
    /// Several calls to the host: after an error a part can be saved, so get it again.
    func update(_ pullRequest: PullRequest, _ change: PullRequestChange) async throws -> PullRequest
    func close(_ number: Int) async throws
    func reopen(_ number: Int) async throws
    func checks(_ sha: String) async throws -> PullRequestChecks
    func timeline(_ number: Int) async throws -> [PullRequestEvent]
    func reviewThreads(_ number: Int) async throws -> [PullRequestThread]
    func submitReview(_ review: PullRequestReview, on number: Int) async throws
    func addComment(_ body: String, on number: Int) async throws
    func reply(_ body: String, to thread: PullRequestThread) async throws
    func setResolved(_ isResolved: Bool, _ thread: PullRequestThread) async throws
    func mergeOptions(_ number: Int) async throws -> PullRequestMergeOptions
    func merge(_ number: Int, _ merge: PullRequestMerge) async throws
    /// The git ref to fetch, nil when the host has none.
    func refspec(_ number: Int) -> String?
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

public enum PullRequests {
    /// The remote with the source branches: the upstream of `branch`, else `origin`, else the first one on a known host.
    static func source(for branch: Branch?, in remotes: [Remote]) -> Remote? {
        let known = remotes.filter { $0.hostingContext != nil }
        return [branch?.upstreamRemoteAndBranch?.remote, "origin"].compactMap { name in known.first { $0.name == name } }.first ?? known.first
    }

    /// nil when the repository is on no host Cairn has pull requests for.
    /// Signs in with the repository's account, as for fetch and push. Without `allowsPrompts` nobody is asked: it throws
    /// `AccountSignInError` when several accounts match or the Keychain is locked. Without an account it reads public data.
    public static func provider(
        for branch: Branch?, remotes: [Remote], allowsPrompts: Bool, in repo: URL,
        signIn: AccountSignIn? = .current, send: @escaping AccountConnectionTest.Send = AccountConnectionTest.send
    ) async throws -> (any PullRequestProvider)? {
        guard let ends = source(for: branch, in: remotes)?.pullRequestEnds(in: remotes), let head = ends.source.hostingContext,
              let context = ends.base.hostingContext, context.provider == .github,
              let owner = context.organization, let name = context.repository, !name.isEmpty else { return nil }
        var account: HostingAccount?, token = ""
        if let signIn, let session = try await RemoteCommand.session(
            for: [context.webURL.absoluteString], allowsPrompts: allowsPrompts, in: repo, signIn: signIn
        ), let found = session.accounts.values.first {
            account = found
            token = try signIn.store.loadToken(for: found) ?? ""
        }
        let client = PullRequestClient(host: context.webServer, account: account, token: token, send: send)
        if !allowsPrompts, let account, AccountSignIn.isRefused(account, at: [client.api]) {
            throw AccountSignInError(reason: .rejected, account: account, host: context.webServer)
        }
        return GitHubPullRequests(context: context, source: head, repository: "\(owner)/\(name)", client: client)
    }
}
