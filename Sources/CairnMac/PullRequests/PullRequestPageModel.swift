import AppKit
import GitCore
import Observation

/// The page of one pull request. It stays while the repository is open, with a comment that is not sent yet.
@MainActor @Observable
final class PullRequestPageModel: Identifiable {
    let number: Int
    /// The repository of the pull request. The current branch can lead to another one later, where the number is something else.
    let context: GitHostingContext
    /// From the list, shown until `detail` is there.
    private var listed: PullRequest?
    private(set) var detail: PullRequestDetail?
    /// Of the last request. What the page showed before it stays.
    private(set) var notice: PullRequestNotice?
    private(set) var isLoading = false
    /// A change is on its way to the host.
    private(set) var isSending = false
    /// Why the last change did not work.
    var failure: String?
    var comment = ""
    /// What others wrote while the page was open, as ids of the conversation.
    var news: [String] = []
    /// A change loads the page again.
    private(set) var token = 0
    @ObservationIgnored private var loadedToken = -1
    @ObservationIgnored private var accounts: Int?

    init(number: Int, context: GitHostingContext, listed: PullRequest?) {
        self.number = number
        self.context = context
        self.listed = listed
    }

    var pullRequest: PullRequest? { detail?.pullRequest ?? listed }
    var title: String { "#\(number) \(pullRequest?.title ?? "")" }

    func refresh() { token += 1 }

    /// Cairn is the active app again: people also answer in the browser.
    func refreshIfOld() {
        if !isLoading, detail?.isFresh() != true { refresh() }
    }

    /// The account changed, and what the last one could see must not stay.
    func forget() {
        (detail, listed, notice, news) = (nil, nil, nil, [])
        refresh()
    }

    /// Runs when the page comes on screen, and when `token` changes. The user opened the page, so it asks the host also
    /// while the check for new commits is off.
    func load(_ repo: RepoModel) async {
        isLoading = false
        let revision = HostingAccountsModel.shared.revision
        defer { accounts = revision }
        // Forgetting starts this again.
        if let accounts, accounts != revision { return forget() }
        let token = token
        if let detail, loadedToken == token, detail.isFresh() { return }
        isLoading = true
        var hasAccount = false
        do {
            let provider = try await provider(repo, allowsPrompts: false)
            hasAccount = provider.hasAccount
            let next = try await PullRequestDetail.load(number, from: provider, after: detail)
            guard !Task.isCancelled, token == self.token else { return }
            if let old = detail {
                let ids = Set(next.items.map(\.id))
                news = (news + next.news(since: old).filter { !news.contains($0) }).filter(ids.contains)
            }
            (detail, notice, loadedToken) = (next, nil, token)
        } catch {
            guard !Task.isCancelled, token == self.token, !(error is CancellationError) else { return }
            notice = PullRequestNotice(error, number: number, on: context, hasAccount: hasAccount, isLoaded: detail != nil)
        }
        isLoading = false
    }

    private func provider(_ repo: RepoModel, allowsPrompts: Bool) async throws -> any PullRequestProvider {
        guard let url = repo.url, let send = RepoModel.pullRequestSend else { throw CancellationError() }
        guard let provider = try await PullRequests.provider(
            for: repo.currentBranch, remotes: repo.remotes, allowsPrompts: allowsPrompts, in: url, send: send
        ), provider.context == context else {
            throw PullRequestError.validation(message: "The current branch belongs to another repository on the host. Check out a branch of \(context.webURL.path().dropFirst()).")
        }
        return provider
    }

    /// Sends a change, then loads the page and the sidebar's list again. False when it did not work.
    @discardableResult
    func send(_ repo: RepoModel, _ change: (any PullRequestProvider) async throws -> Void) async -> Bool {
        guard !isSending else { return false }
        isSending = true
        failure = nil
        defer { isSending = false }
        do {
            try await change(provider(repo, allowsPrompts: true))
        } catch is CancellationError {
            return false
        } catch {
            failure = "\(error)"
            // It may have worked.
            if case PullRequestError.unconfirmed = error { refresh() }
            return false
        }
        refresh()
        repo.pullRequestsChanged()
        return true
    }

    func sendComment(_ repo: RepoModel) async {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if await send(repo, { try await $0.addComment(text, on: self.number) }) { comment = "" }
    }

    /// Saves the user's own change, or returns what someone else wrote meanwhile when both changed the same.
    func save(_ mine: PullRequestText, opened: PullRequestText, _ repo: RepoModel) async -> (isSaved: Bool, theirs: PullRequestText?) {
        var theirs: PullRequestText?
        let isSaved = await send(repo) { provider in
            let latest = try await provider.get(self.number), text = PullRequestText(latest)
            if mine.conflicts(with: text, opened: opened) { theirs = text; return }
            if let change = mine.change(from: opened) { _ = try await provider.update(latest, change) }
        }
        return (isSaved && theirs == nil, theirs)
    }
}
