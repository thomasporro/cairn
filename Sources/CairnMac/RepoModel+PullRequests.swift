import AppKit
import GitCore
import SwiftUI

/// The pull requests in the sidebar. `PullRequestList` in GitCore decides what to show and when to ask again.
extension RepoModel {
    /// nil in a test run until a check sets it, so that no test reaches the network.
    static var pullRequestSend: AccountConnectionTest.Send? = ProcessInfo.processInfo.environment["APP_STORE"]?.isEmpty == false
        ? nil : AccountConnectionTest.send

    /// A change starts `refreshPullRequests` again.
    struct PullRequestKey: Hashable {
        let model: ObjectIdentifier
        let context: GitHostingContext?
        let accounts: Int
        let filter: PullRequestListFilter
        let isOn: Bool
        let token: Int
    }

    var pullRequestKey: PullRequestKey {
        PullRequestKey(
            model: id, context: pullRequestContext, accounts: HostingAccountsModel.shared.revision, filter: uiState.pullRequestFilter,
            isOn: asksForPullRequests, token: pullRequestToken
        )
    }

    /// Off with the check for new commits: then nothing but git's own commands uses the network.
    var asksForPullRequests: Bool { AppSettings.shared.value.backgroundFetch != .off }

    var shownPullRequests: [PullRequest] { pullRequests.items(for: uiState.pullRequestFilter) }

    var pullRequestNotice: PullRequestNotice? {
        pullRequestContext.flatMap { pullRequests.notice(for: uiState.pullRequestFilter, on: $0) }
    }

    /// Runs while the repository is on screen. Never on a timer: it only waits when a push came right after the last answer,
    /// or until the host answers again.
    func refreshPullRequests() async {
        isLoadingPullRequests = false
        let key = pullRequestKey
        if let last = pullRequestSource, last.context != key.context || last.accounts != key.accounts {
            pullRequests = PullRequestList()
            updatePullRequestBadges()
        }
        pullRequestSource = key
        guard let url, key.context != nil, key.isOn, let send = Self.pullRequestSend else { return }
        while !Task.isCancelled {
            switch pullRequests.step(for: key.filter, changed: pullRequestsChangedAt) {
            case .skip: return
            case .wait(let until):
                try? await Task.sleep(for: .seconds(max(until.timeIntervalSinceNow, 0)))
                continue
            case .ask: break
            }
            isLoadingPullRequests = true
            let next = try? await pullRequests.refreshed(key.filter, for: currentBranch, remotes: remotes, in: url, send: send)
            // The refresh that took over shows its own spinner.
            // SwiftUI cancels this one a moment after the key changed, and an answer from before must not count as new.
            guard !Task.isCancelled, self.url == url, pullRequestKey == key else { return }
            isLoadingPullRequests = false
            guard let next else { return }
            pullRequestsChangedAt = nil
            pullRequests = next
            updatePullRequestBadges()
            if next.retry == nil { return }
        }
    }

    /// The Refresh item. An answer of the last 30 seconds stays.
    func requestPullRequestRefresh() { pullRequestToken += 1 }

    /// After a fetch or push: the last answer is old, also when it just came.
    func pullRequestsChanged() {
        pullRequestsChangedAt = .now
        pullRequestToken += 1
    }

    /// The repository uses another account now.
    func pullRequestAccountChanged() {
        pullRequests = PullRequestList()
        updatePullRequestBadges()
        pullRequestToken += 1
    }

    /// The user wants to choose the account, or to open the Keychain. The background never asks.
    func signInForPullRequests() async {
        guard let url, let send = Self.pullRequestSend else { return }
        do {
            _ = try await PullRequests.provider(for: currentBranch, remotes: remotes, allowsPrompts: true, in: url, send: send)
            requestPullRequestRefresh()
        } catch {
            showFailure("Couldn’t Sign In", error)
        }
    }

    func setPullRequestFilter(_ filter: PullRequestListFilter) {
        uiState.pullRequestFilter = filter
        persistUIState()
    }

    /// After the branches, remotes or pull requests changed.
    func updatePullRequestBadges() {
        let context = Self.pullRequestSend == nil ? nil : PullRequests.context(for: currentBranch, remotes: remotes)
        if pullRequestContext != context { pullRequestContext = context }
        let byBranch = context.map { pullRequests.byBranch(branches, remotes: remotes, on: $0) } ?? [:]
        if pullRequestsByBranch != byBranch { pullRequestsByBranch = byBranch }
        let byHead = context == nil ? [:] : pullRequests.byHead
        if pullRequestsByHead != byHead { pullRequestsByHead = byHead }
    }

    /// In the browser, until Cairn has a page for it (S-098).
    func openPullRequest(_ item: PullRequest) {
        // The address is the server's own answer.
        guard ["https", "http"].contains(item.webURL.scheme?.lowercased()) else { return }
        if let testOpen = Self.testOpenPullRequest { testOpen(item.webURL) } else { NSWorkspace.shared.open(item.webURL) }
    }

    /// Takes the address instead of the browser in self-checks.
    static var testOpenPullRequest: ((URL) -> Void)?
}

/// A view of its own, so that a change of the key does not draw the window again.
struct PullRequestRefresher: ViewModifier {
    let model: RepoModel

    func body(content: Content) -> some View {
        content.task(id: model.pullRequestKey) { await model.refreshPullRequests() }
    }
}
