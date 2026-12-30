import Foundation

/// The filter menu of the sidebar's list.
public enum PullRequestListFilter: String, Codable, CaseIterable, Sendable {
    case open, mine, reviewRequested, assigned, draft, recentlyClosed

    public var title: String {
        switch self {
        case .open: "Open"
        case .mine: "Mine"
        case .reviewRequested: "Review Requested"
        case .assigned: "Assigned to Me"
        case .draft: "Draft"
        case .recentlyClosed: "Recently Closed"
        }
    }

    var filter: PullRequestFilter {
        switch self {
        case .open, .recentlyClosed: .all
        case .mine: .mine
        case .reviewRequested: .reviewRequested
        case .assigned: .assigned
        case .draft: .draft
        }
    }
}

/// Why the list is missing or old, and what the user can do about it.
public enum PullRequestNotice: Sendable {
    /// The account to start from in the sheet for a new one.
    case connect(HostingAccount)
    /// The account has to be chosen or fixed.
    case signIn(AccountSignInError)
    case message(String)

    /// `number` is nil for the list. `isLoaded` when an older answer is still shown.
    public init(_ error: any Error, number: Int?, on context: GitHostingContext, hasAccount: Bool, isLoaded: Bool) {
        let connect = PullRequestNotice.connect(HostingAccount(provider: context.provider, host: context.webServer))
        self = switch error {
        case let error as AccountSignInError: error.reason == .noAccount ? connect : .signIn(error)
        // A private repository, as the host does not say.
        case PullRequestError.notFound where !hasAccount: connect
        case PullRequestError.notFound: .message(number.map { "Pull request #\($0) was not found, or this account can’t see it." }
            ?? "The repository was not found, or this account can’t see it.")
        case PullRequestError.offline: .message(!isLoaded ? "Offline" : number == nil ? "Offline, showing the last list" : "Offline, showing the last answer")
        case PullRequestError.missingPermission(let name, _) where !name.isEmpty:
            .message("This token cannot read pull requests. Add the Pull requests permission.")
        default: .message("\(error)")
        }
    }

    public var text: String {
        switch self {
        case .connect(let account): "Connect your \(HostingAccount.displayName(for: account.provider)) account to see pull requests."
        case .signIn(let error): error.description
        case .message(let text): text
        }
    }
}

/// The pull requests the sidebar shows, and when to ask the host again.
public struct PullRequestList: Sendable {
    /// Every open one, whatever the filter shows: branches and commits have a badge for them.
    public private(set) var open: [PullRequest] = []
    private var closed: [PullRequest]?
    private var login: String?
    private var hasAccount = false
    /// When the host last answered.
    public private(set) var loaded: Date?
    /// Of the last request. The list before it stays.
    private var error: (any Error)?

    static let recentDays = 14
    static let cacheSeconds: TimeInterval = 30
    /// GitHub gives a pull request its new head commit a moment after the push.
    /// shortcut: a fixed wait, compare the head with the pushed commit if badges still lag behind.
    static let changeSeconds: TimeInterval = 3

    public init() {}

    public func items(for filter: PullRequestListFilter) -> [PullRequest] {
        if filter == .recentlyClosed { return closed ?? [] }
        return open.filter { filter.filter.includes($0, login: login) }
    }

    /// Asks the host. After an error the list is the old one, with a notice. Throws only when it was cancelled.
    public func refreshed(
        _ filter: PullRequestListFilter, for branch: Branch?, remotes: [Remote], in repo: URL,
        signIn: AccountSignIn? = .current, now: Date = .now, send: @escaping AccountConnectionTest.Send
    ) async throws -> PullRequestList {
        var next = self
        next.error = nil
        do {
            guard let provider = try await PullRequests.provider(
                for: branch, remotes: remotes, allowsPrompts: false, in: repo, signIn: signIn, send: send
            ) else { return PullRequestList() }
            next.hasAccount = provider.hasAccount
            let open = try await provider.list(state: .open, filter: .all, since: nil)
            var closed: [PullRequest]?, login: String?
            if filter == .recentlyClosed {
                let since = now - Double(Self.recentDays * 86400)
                closed = try await provider.list(state: .closed, filter: .all, since: since).filter { $0.closed ?? .distantPast >= since }
            }
            if filter.filter.needsLogin, provider.hasAccount { login = try await provider.login() }
            (next.open, next.closed, next.login, next.loaded) = (open.map(keepingKnown), closed, login, now)
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            next.error = if case PullRequestError.rateLimited(let until) = error {
                // The host's clock can be behind this one: its time would already be over, and Cairn would ask without a break.
                PullRequestError.rateLimited(until: max(until, now + 60))
            } else { error }
        }
        return next
    }

    /// Checks and reviews are asked for apart from the list. Without an answer the last known ones stay.
    private func keepingKnown(_ item: PullRequest) -> PullRequest {
        guard let old = open.first(where: { $0.hostID == item.hostID }) else { return item }
        var item = item
        item.reviewDecision = item.reviewDecision ?? old.reviewDecision
        if item.source.sha == old.source.sha { item.checks = item.checks ?? old.checks }
        return item
    }

    /// Whether the host has answered what this filter needs. Before that an empty list says nothing.
    public func isLoaded(for filter: PullRequestListFilter) -> Bool {
        guard loaded != nil else { return false }
        return filter == .recentlyClosed ? closed != nil : !filter.filter.needsLogin || login != nil || !hasAccount
    }

    public enum Step: Equatable, Sendable { case skip, wait(until: Date), ask }

    /// Whether to ask the host. `changed` is when a fetch or push made the last answer old.
    public func step(for filter: PullRequestListFilter, changed: Date?, now: Date = .now) -> Step {
        if let retry, retry > now { return .wait(until: retry) }
        let settled = loaded == nil ? nil : changed.map { $0 + Self.changeSeconds }
        if error == nil, isLoaded(for: filter), let loaded, now < loaded + Self.cacheSeconds {
            return settled.map { .wait(until: max($0, loaded + Self.cacheSeconds)) } ?? .skip
        }
        if let settled, settled > now { return .wait(until: settled) }
        return .ask
    }

    /// When the host answers again after too many requests.
    public var retry: Date? {
        guard case .rateLimited(let until) = error as? PullRequestError else { return nil }
        return until
    }

    public func notice(for filter: PullRequestListFilter, on context: GitHostingContext) -> PullRequestNotice? {
        let connect = PullRequestNotice.connect(HostingAccount(provider: context.provider, host: context.webServer))
        guard let error else { return loaded != nil && !hasAccount && filter.filter.needsLogin ? connect : nil }
        if case PullRequestError.rateLimited(let until) = error {
            let host = HostingAccount.displayName(for: context.provider)
            return .message("\(host) limit reached, retrying at \(until.formatted(date: .omitted, time: .shortened))")
        }
        return PullRequestNotice(error, number: nil, on: context, hasAccount: hasAccount, isLoaded: isLoaded(for: filter))
    }

    // MARK: Badges

    /// The open pull request of each branch, by ref. The branch of a fork with the same name is another one.
    public func byBranch(_ branches: [Branch], remotes: [Remote], on context: GitHostingContext) -> [String: PullRequest] {
        guard !open.isEmpty else { return [:] }
        func key(_ repository: String, _ branch: String) -> String { "\(repository.lowercased()):\(branch)" }
        // The last updated comes first and wins.
        let bySource = Dictionary(open.compactMap { item in
            // The remote can still have the old name of a renamed repository.
            (item.isFromFork ? item.source.repository : context.fullName).map { (key($0, item.source.name), item) }
        }) { first, _ in first }
        let repositories = Dictionary(remotes.map { remote in
            (remote.name, [remote.url, remote.pushURL].compactMap { $0.flatMap(GitHostingService.hostingContext) }
                .filter { $0.webServer == context.webServer }.compactMap(\.fullName))
        }) { first, _ in first }
        var found: [String: PullRequest] = [:]
        for branch in branches {
            let pair = branch.remoteAndBranch ?? branch.upstreamRemoteAndBranch
            // Without an upstream only the name can tell, on any remote.
            let places = pair.map { repositories[$0.remote] ?? [] } ?? repositories.values.flatMap(\.self).sorted()
            found[branch.ref] = places.lazy.compactMap { bySource[key($0, pair?.branch ?? branch.name)] }.first
                ?? open.first { $0.isCopy(branch) }
        }
        return found
    }

    /// The open pull request of each head commit, by SHA.
    public var byHead: [String: PullRequest] {
        Dictionary(open.map { ($0.source.sha, $0) }) { first, _ in first }
    }
}

extension PullRequest {
    /// For VoiceOver: everything the row shows with icons.
    public var spokenDescription: String {
        var parts = ["Pull request \(number)", title, "by \(author.login)"]
        switch state {
        case .open: parts.append("open")
        case .draft: parts.append("draft")
        case .merged: parts.append("merged")
        case .closed: parts.append("closed")
        }
        if let text = checks?.description { parts.append(text.lowercased()) }
        if let text = reviewDecision?.description { parts.append(text.lowercased()) }
        parts.append("updated \(updated.formatted(.relative(presentation: .numeric, unitsStyle: .wide)))")
        return parts.joined(separator: ", ")
    }
}

extension PullRequestCheck.State {
    /// nil when there is nothing to tell.
    public var description: String? {
        switch self {
        case .pending: "Checks pending"
        case .passing: "Checks passing"
        case .failing: "Checks failing"
        case .neutral: nil
        }
    }
}

extension PullRequest.ReviewDecision {
    /// nil when there is nothing to tell.
    public var description: String? {
        switch self {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .reviewRequired, .notRequired: nil
        }
    }
}
