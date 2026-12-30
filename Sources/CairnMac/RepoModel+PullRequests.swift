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
        for page in pullRequestPages { page.forget() }
    }

    /// The user wants to choose the account, or to open the Keychain. The background never asks.
    func signInForPullRequests() async {
        guard let url, let send = Self.pullRequestSend else { return }
        do {
            _ = try await PullRequests.provider(for: currentBranch, remotes: remotes, allowsPrompts: true, in: url, send: send)
            requestPullRequestRefresh()
            openPullRequestPage?.refresh()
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

    // MARK: After a merge

    /// Fetches, so that History shows the merge, and offers what usually comes next.
    func pullRequestMerged(_ item: PullRequest, on context: GitHostingContext, isBranchDeleted: Bool, notDeleted: String?) async {
        let remote = PullRequestChanges.remote(of: context, in: remotes)
        if let remote, PullRequestPageModel.testFetch == nil { await fetchRemote(remote) }
        let target = remote.flatMap { item.targetBranch(in: branches, remote: $0.name) }.flatMap { $0.isCurrent || !isCheckedOutAnywhere($0) ? $0 : nil }
        let leftover = isBranchDeleted ? remote.flatMap { item.leftoverBranch(in: branches, remote: $0.name) }.flatMap { isCheckedOutAnywhere($0) ? nil : $0 } : nil
        var toast = AppToast(
            kind: notDeleted == nil ? .info : .warning, title: "Merged \(item.reference) into \(item.target.name)",
            message: notDeleted.map { "The source branch was not deleted. \($0)" } ?? item.title,
            action: target.map { .pullBranch($0.name, isCurrent: $0.isCurrent) }
        )
        toast.secondAction = leftover.map { .deleteLocalBranch($0.name, sha: $0.head) }
        showToast(toast)
    }

    /// The sheet for the current branch, because it changes files. Another one only moves on.
    func pullAfterMerge(_ name: String) {
        guard let branch = branches.first(where: { $0.isLocal && $0.name == name }) else { return }
        if branch.isCurrent { activeSheet = .pull } else if branch.ahead == 0, !isCheckedOutAnywhere(branch) { Task { await fastForward(branch) } }
    }

    /// Only while it still has the commit that was merged.
    func deleteMergedBranch(_ name: String, sha: String) async {
        guard let url, let branch = branches.first(where: { $0.isLocal && $0.name == name }), branch.head == sha, !isCheckedOutAnywhere(branch) else {
            return showToast(AppToast(kind: .warning, title: "\(name) Was Not Deleted", message: "It changed after the merge, or it is checked out."))
        }
        do {
            try await withWatcherSuspended { try await BranchCommand.deleteLocal(name: name, force: true, in: url) }
            await reload()
        } catch {
            showFailure("Couldn’t Delete \(name)", error)
        }
    }

    // MARK: Page

    /// The page on screen.
    var openPullRequestPage: PullRequestPageModel? {
        guard case .pullRequest(let number) = page else { return nil }
        return pullRequestPages.first { $0.number == number }
    }

    func openPullRequest(_ item: PullRequest) {
        guard let context = pullRequestContext else { return }
        openPullRequest(pullRequestPages.first { $0.number == item.number && $0.context == context }
            ?? PullRequestPageModel(number: item.number, context: context, listed: item))
    }

    func openPullRequest(_ page: PullRequestPageModel) {
        let target = SidebarSelection.pullRequest(page.number)
        // A selected pull request or remote is not the page behind it.
        if self.page != target {
            var behind = self.page
            if behind == .allBranches, let selection = sidebarSelection {
                switch selection {
                case .branch, .tag: behind = selection
                default: break
                }
            }
            pagesBehindPullRequest.insert(behind, at: 0)
        }
        pullRequestPages.removeAll { $0.number == page.number }
        pullRequestPages.insert(page, at: 0)
        sidebarSelection = target
        self.page = target
    }

    func closePullRequest() {
        guard let target = pagesBehindPullRequest.first else { return sidebarSelection = .allBranches }
        guard case .pullRequest(let number) = target, let page = pullRequestPages.first(where: { $0.number == number }) else { return sidebarSelection = target }
        let rest = Array(pagesBehindPullRequest.dropFirst())
        openPullRequest(page)
        pagesBehindPullRequest = rest
    }

    /// A commit of a pull request: in History when the repository has it, else on the host's page.
    func openCommit(_ sha: String, on context: GitHostingContext) async {
        guard let url else { return }
        let full = try? await Git.run(["rev-parse", "--verify", "--quiet", "\(sha)^{commit}"], in: url).trimmingCharacters(in: .whitespacesAndNewlines)
        // A commit can be there without a branch, and then History does not list it.
        if let full, !full.isEmpty, let refs = try? await Git.run(["for-each-ref", "--count=1", "--contains", full, "refs/heads", "refs/remotes", "refs/tags"], in: url), !refs.isEmpty {
            sidebarSelection = .allBranches
            selectCommit(sha: full)
        } else {
            openInBrowser(context.webURL.appending(path: "commit/\(sha)"))
        }
    }

    func openInBrowser(_ url: URL) {
        guard ["https", "http", "mailto"].contains(url.scheme?.lowercased()) else { return }
        if let testOpen = Self.testOpenPullRequest { testOpen(url) } else { NSWorkspace.shared.open(url) }
    }

    func openPullRequestInBrowser(_ item: PullRequest) {
        // The address is the server's own answer.
        openInBrowser(item.webURL)
    }

    /// Takes the address instead of the browser in self-checks.
    static var testOpenPullRequest: ((URL) -> Void)?
}

/// A view of its own, so that a change of the key does not draw the window again.
struct PullRequestRefresher: ViewModifier {
    let model: RepoModel

    func body(content: Content) -> some View {
        content
            .task(id: model.pullRequestKey) { await model.refreshPullRequests() }
            .task(id: PageKey(page: model.openPullRequestPage.map(ObjectIdentifier.init), token: model.openPullRequestPage?.token ?? 0, accounts: HostingAccountsModel.shared.revision)) {
                await model.openPullRequestPage?.load(model)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.openPullRequestPage?.refreshIfOld()
            }
    }

    private struct PageKey: Hashable {
        let page: ObjectIdentifier?
        let token: Int
        let accounts: Int
    }
}
