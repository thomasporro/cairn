import AppKit
import GitCore
import Observation

enum PullRequestTab: String, CaseIterable, Identifiable {
    case conversation, commits, files

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

extension CommitDetailTab {
    /// The one with the same key.
    var pullRequestTab: PullRequestTab {
        switch self {
        case .info: .conversation
        case .changes: .commits
        case .files: .files
        }
    }
}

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

    // Commits and files. Git gets them when one of the two tabs is opened first.
    var tab = PullRequestTab.conversation {
        didSet { if tab != .conversation { wantsChanges = true } }
    }
    private(set) var wantsChanges = false
    private(set) var changes: PullRequestChanges?
    private(set) var isLoadingChanges = false
    /// The user stopped it.
    private(set) var isChangesStopped = false
    var changesFailure: String?
    private(set) var changesToken = 0
    @ObservationIgnored private var loadedChanges: ChangesTask?
    /// The user asked for it, so git may ask for a password.
    @ObservationIgnored private var changesMayAsk = false
    private(set) var signatures: [String: CommitSignatureStatus] = [:]
    /// What the Files tab shows.
    var range = PullRequestRange.all
    /// In the Commits tab.
    var selectedCommit: Commit.ID?
    private(set) var files: [PullRequestRange: PullRequestFiles] = [:]
    private(set) var filesFailure: [PullRequestRange: String] = [:]
    var selectedFile: FileChange.ID?
    var filesFilter = ""
    /// Generated files the user wants to see.
    var shownGenerated: Set<String> = []
    @ObservationIgnored private var viewedTask: Task<Void, Never>?

    // The user's own review. The text stays when the popover closes.
    var isReviewing = false
    var reviewText = ""
    var verdict = PullRequestReview.Verdict.comment
    private(set) var reviewFailure: String?
    /// The last commit the user has seen, which a review is about.
    private(set) var seen: String?

    /// Where its diff starts.
    private var seenBase: String?

    // Comments on lines.
    /// Answers being written, by the id of their thread.
    var replies: [String: String] = [:]
    /// The comment being written. Its text is apart, so that typing does not draw the whole diff again.
    private(set) var draft: PendingComment?
    var draftText = ""
    /// Pending comments from an older commit where they are in the files on screen.
    private(set) var placed: [UUID: PendingComment] = [:]
    private(set) var placedTask: PlaceTask?

    /// What the host says about a merge. Asked for when the sheet opens.
    private(set) var mergeOptions: PullRequestMergeOptions?
    private(set) var mergeFailure: String?

    /// Takes the place of git's fetch in self-checks.
    static var testFetch: PullRequestChanges.Fetch?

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
        (changes, loadedChanges, files, filesFailure, seen) = (nil, nil, [:], [:], nil)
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

// MARK: - Review

extension PullRequestPageModel {
    private var latest: String? { detail.map { PullRequestChanges.latest(host: $0.pullRequest.source.sha, fetched: changes) } }

    var hasNewCommits: Bool { seen != nil && latest != nil && seen != latest }

    func openReview(_ repo: RepoModel) {
        guard let detail, let first = detail.verdicts.first else { return }
        if seen == nil { (seen, seenBase) = (latest, changes?.base) }
        // They need the commits.
        if !pending(repo).isEmpty { wantsChanges = true }
        if !detail.verdicts.contains(verdict) { verdict = first }
        reviewFailure = nil
        isReviewing = true
    }

    /// What was pushed after the commit the user has seen.
    func showNewChanges() {
        guard let old = seen else { return }
        isReviewing = false
        (range, tab, seen, seenBase) = (.sinceReview(old), .files, latest, nil)
    }

    func sendReview(_ repo: RepoModel) async {
        let pending = pending(repo), verdict = verdict, text = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let item = detail?.pullRequest, let seen, PullRequestReview.isComplete(verdict, body: text, hasComments: !pending.isEmpty) else { return }
        reviewFailure = nil
        var partly: Set<PendingComment.ID> = []
        guard await send(repo, {
            let placed = try await self.place(pending, repo)
            do {
                try await $0.submitReview(PullRequestReview(verdict: verdict, body: text, sha: seen, pending: pending, placed: placed), on: self.number)
            } catch let error as PartlySentReview {
                partly = Set(placed.prefix(error.sent).map(\.id))
                throw error.reason
            }
        }) else {
            // Not a second time.
            if !partly.isEmpty {
                setPending(self.pending(repo).filter { !partly.contains($0.id) }, repo)
                refresh()
            }
            // The popover covers the page.
            (reviewFailure, failure) = (failure, nil)
            return
        }
        let sent = Set(pending.map(\.id))
        setPending(self.pending(repo).filter { !sent.contains($0.id) }, repo)
        (isReviewing, reviewText, self.verdict) = (false, "", .comment)
        repo.showToast(AppToast(kind: .info, title: "\(verdict.done) \(item.reference)", message: item.title))
    }
}

// MARK: - Merge

extension PullRequestPageModel {
    var canMerge: Bool {
        guard let detail, detail.hasAccount, detail.pullRequest.state == .open || detail.pullRequest.state == .draft else { return false }
        return detail.access?.canMerge != false
    }

    func blockers(_ item: PullRequest) -> [PullRequestBlocker] {
        guard let mergeOptions, let detail else { return [] }
        return mergeOptions.blockers(detail, sha: item.source.sha)
    }

    /// The host can need some seconds to find out.
    func loadMergeOptions(_ repo: RepoModel) async {
        (mergeOptions, mergeFailure) = (nil, nil)
        refreshIfOld()
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            do {
                let options = try await provider(repo, allowsPrompts: true).mergeOptions(number)
                guard !Task.isCancelled else { return }
                mergeOptions = options
                if options.state != .unknown { return }
            } catch {
                if !Task.isCancelled { mergeFailure = "\(error)" }
                return
            }
        }
    }

    /// The sheet covers the page, so it shows what went wrong.
    private func sendFromSheet(_ repo: RepoModel, _ change: (any PullRequestProvider) async throws -> Void) async -> Bool {
        mergeFailure = nil
        let isSent = await send(repo, change)
        (mergeFailure, failure) = (failure, nil)
        return isSent
    }

    func merge(_ merge: PullRequestMerge, _ item: PullRequest, deletesBranch: Bool, _ repo: RepoModel) async -> Bool {
        let alwaysDeletes = mergeOptions?.deletesBranch == true
        var notDeleted: String?
        let isMerged = await sendFromSheet(repo) { provider in
            do { try await provider.merge(self.number, merge) } catch PullRequestError.conflict {
                self.refresh()
                throw PullRequestError.conflict(message: "New commits were pushed, review them first.")
            }
            if deletesBranch, !alwaysDeletes, self.mergeOptions?.deletesWithMerge != true, !item.isFromFork {
                do { try await provider.deleteBranch(item.source.name) } catch { notDeleted = "\(error)" }
            }
        }
        guard isMerged else { return false }
        repo.uiState.pullRequestMergeMethod = merge.method.rawValue
        repo.persistUIState()
        // The sheet need not wait for git.
        Task { await repo.pullRequestMerged(item, on: context, isBranchDeleted: (deletesBranch || alwaysDeletes) && notDeleted == nil, notDeleted: notDeleted) }
        return true
    }

    /// nil turns it off.
    func setAutoMerge(_ merge: PullRequestMerge?, _ item: PullRequest, _ repo: RepoModel) async -> Bool {
        let isSent = await sendFromSheet(repo) { try await $0.setAutoMerge(merge, on: item) }
        if merge == nil { (failure, mergeFailure) = (mergeFailure, nil) }
        if isSent, let merge {
            repo.uiState.pullRequestMergeMethod = merge.method.rawValue
            repo.persistUIState()
        }
        return isSent
    }

    func updateBranch(_ item: PullRequest, _ repo: RepoModel) async -> Bool {
        guard await sendFromSheet(repo, { try await $0.updateBranch(item) }) else { return false }
        repo.showToast(AppToast(kind: .info, title: "Updating \(item.reference)", message: "The checks start again. Merge it when they are done."))
        return true
    }

    func markReady(_ item: PullRequest, _ repo: RepoModel) async {
        if await sendFromSheet(repo, { _ = try await $0.update(item, PullRequestChange(isDraft: false)) }) { await loadMergeOptions(repo) }
    }
}

// MARK: - Comments on lines

extension PullRequestPageModel {
    struct PlaceTask: Hashable {
        let start: String
        let end: String
        let comments: [PendingComment]
    }

    var threads: [PullRequestThread] {
        (detail?.items ?? []).compactMap { if case .thread(let thread) = $0 { thread } else { nil } }
    }

    /// Someone would lose text if the box closed.
    var isWriting: Bool { draft != nil && !draftText.allSatisfy(\.isWhitespace) }

    func pending(_ repo: RepoModel) -> [PendingComment] { repo.uiState.pendingComments(of: viewedKey) }

    /// Comments on a file, with the user's own.
    func commentCount(_ path: String, _ repo: RepoModel) -> Int {
        threads.filter { $0.path == path }.reduce(0) { $0 + $1.comments.count } + pending(repo).count { $0.path == path }
    }

    private func setPending(_ comments: [PendingComment], _ repo: RepoModel) {
        repo.uiState.setPendingComments(comments, of: viewedKey)
        repo.persistUIState()
    }

    /// Opens the box on these lines, or moves it there with its text.
    func write(on place: PendingComment) {
        if draft == nil { (draft, draftText) = (place, "") } else { draft?.move(to: place) }
    }

    func edit(_ comment: PendingComment) { (draft, draftText) = (comment, comment.body) }
    func closeDraft() { (draft, draftText) = (nil, "") }
    func delete(_ comment: PendingComment, _ repo: RepoModel) { setPending(pending(repo).filter { $0.id != comment.id }, repo) }

    func suggestChange() {
        guard let draft else { return }
        draftText += (draftText.isEmpty || draftText.hasSuffix("\n") ? "" : "\n") + draft.suggestion + "\n"
    }

    /// Keeps the comment for the review.
    func addDraft(_ repo: RepoModel) {
        guard var comment = draft, isWriting else { return }
        comment.body = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = pending(repo)
        if let index = all.firstIndex(where: { $0.id == comment.id }) { all[index] = comment } else { all.append(comment) }
        setPending(all, repo)
        closeDraft()
    }

    /// Sends one comment now.
    func sendDraft(_ repo: RepoModel) async {
        guard var comment = draft, isWriting, let changes else { return }
        comment.body = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if await send(repo, {
            guard let url = repo.url else { throw CancellationError() }
            let placed = try await PendingComment.place([comment], from: changes.base, to: changes.head, in: url)
            if placed.isEmpty { throw PullRequestError.validation(message: "\(HostingAccount.displayName(for: self.context.provider)) takes no comment on this line. Add it to your review: it goes into the text.") }
            try await $0.submitReview(PullRequestReview(verdict: .comment, body: "", sha: changes.head, pending: placed, placed: placed), on: self.number)
        }) { closeDraft() }
    }

    func reply(to thread: PullRequestThread, _ repo: RepoModel) async {
        guard let text = replies[thread.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        if await send(repo, { try await $0.reply(text, to: thread) }) { replies[thread.id] = nil }
    }

    func setResolved(_ isResolved: Bool, _ thread: PullRequestThread, _ repo: RepoModel) async -> Bool {
        await send(repo) { try await $0.setResolved(isResolved, thread) }
    }

    /// In the diff the review is about.
    func place(_ comments: [PendingComment], _ repo: RepoModel) async throws -> [PendingComment] {
        if comments.isEmpty { return [] }
        guard let url = repo.url, let seen, let base = seenBase ?? changes?.base,
              let placed = try? await PendingComment.place(comments, from: base, to: seen, in: url) else {
            try Task.checkCancellation()
            throw PullRequestError.validation(message: "Cairn does not have the commits of this pull request yet. Open Files, then send your review again.")
        }
        return placed
    }

    /// nil when its lines changed.
    func current(_ comment: PendingComment, in files: PullRequestFiles) -> PendingComment? {
        if comment.commit == (comment.side == .left ? files.start : files.end) { return comment }
        // Not what was found for other files.
        return placedTask?.start == files.start && placedTask?.end == files.end ? placed[comment.id] : nil
    }

    /// nil when every comment is about the files on screen.
    func placeTask(_ files: PullRequestFiles, _ repo: RepoModel) -> PlaceTask? {
        let old = (pending(repo) + [draft].compactMap { $0 }).filter { $0.commit != ($0.side == .left ? files.start : files.end) }
        return old.isEmpty ? nil : PlaceTask(start: files.start, end: files.end, comments: old)
    }

    func placeComments(_ task: PlaceTask?, _ repo: RepoModel) async {
        guard task != placedTask else { return }
        placed = [:]
        if let task, let url = repo.url {
            let found = (try? await PendingComment.place(task.comments, from: task.start, to: task.end, in: url)) ?? []
            guard !Task.isCancelled else { return }
            placed = Dictionary(found.map { ($0.id, $0) }) { first, _ in first }
        }
        placedTask = task
    }
}

// MARK: - Commits and files

extension PullRequestPageModel {
    struct ChangesTask: Hashable {
        let key: PullRequest.ChangesKey
        let token: Int
    }

    /// nil while nobody wants them.
    var changesTask: ChangesTask? {
        guard wantsChanges, !isChangesStopped, let item = detail?.pullRequest else { return nil }
        return ChangesTask(key: item.changesKey, token: changesToken)
    }

    struct FilesTask: Hashable {
        let range: PullRequestRange
        let start: String
        let end: String
    }

    /// The part on screen.
    var shownRange: PullRequestRange? {
        switch tab {
        case .conversation: nil
        case .commits: selectedCommit.map { .commit($0) }
        case .files: range
        }
    }

    var filesTask: FilesTask? {
        guard let changes, let range = shownRange, filesFailure[range] == nil else { return nil }
        let ends = changes.ends(of: range)
        return FilesTask(range: range, start: ends.start, end: ends.end)
    }

    func stopChanges() { (isChangesStopped, isLoadingChanges) = (true, false) }

    /// Gets them again, also after Cancel.
    func getChanges() {
        (isChangesStopped, changesFailure, changesMayAsk) = (false, nil, true)
        changesToken += 1
    }

    func retryFiles(_ range: PullRequestRange) { filesFailure[range] = nil }

    /// What was there stays on screen until the new ones have come.
    func loadChanges(_ repo: RepoModel) async {
        guard let task = changesTask, task != loadedChanges, let url = repo.url, let item = detail?.pullRequest else {
            isLoadingChanges = false
            return
        }
        isLoadingChanges = true
        do {
            guard let remote = changesRemote(repo) else {
                throw PullRequestError.validation(message: "No remote fetches from \(context.webURL.path().dropFirst()). Add one to see the changes.")
            }
            let provider = try await provider(repo, allowsPrompts: changesMayAsk)
            guard let refspec = provider.refspec(item) else { throw PullRequestError.notFound }
            let fetch = Self.testFetch ?? PullRequestChanges.fetch
            let next = try await PullRequestChanges.load(item, refspec: refspec, remote: remote, allowsPrompts: changesMayAsk, in: url, fetch: fetch)
            guard !Task.isCancelled else { return }
            (loadedChanges, changesFailure, changesMayAsk, isLoadingChanges) = (task, nil, false, false)
            guard next != changes else { return }
            if next.head != changes?.head || next.base != changes?.base { (files, filesFailure, signatures) = ([:], [:], [:]) }
            if changes == nil { (seen, seenBase) = (next.head, next.base) }
            changes = next
            if case .commit(let sha) = range, !next.commits.contains(where: { $0.id == sha }) { range = .all }
            if !next.commits.contains(where: { $0.id == selectedCommit }) { selectedCommit = next.commits.first?.id }
            let signatures = await next.signatures(in: url)
            if !Task.isCancelled, changes == next { self.signatures = signatures }
        } catch {
            guard !Task.isCancelled else { return }
            (changesFailure, changesMayAsk, isLoadingChanges) = ("\(error)", false, false)
        }
    }

    private func changesRemote(_ repo: RepoModel) -> String? { PullRequestChanges.remote(of: context, in: repo.remotes)?.name }

    func loadFiles(_ repo: RepoModel) async {
        guard let task = filesTask, let changes, let url = repo.url else { return }
        if files[task.range] == nil {
            do {
                let loaded = try await PullRequestFiles.load(
                    task.range, of: changes, remote: changesRemote(repo) ?? "", allowsPrompts: false, in: url, fetch: Self.testFetch ?? PullRequestChanges.fetch
                )
                guard !Task.isCancelled, changes == self.changes else { return }
                files[task.range] = loaded
            } catch {
                guard !Task.isCancelled else { return }
                filesFailure[task.range] = "\(error)"
                return
            }
        }
        if let loaded = files[task.range]?.files, !loaded.contains(where: { $0.id == selectedFile }) { selectedFile = loaded.first?.id }
    }

    // MARK: Viewed

    var viewedKey: String { RepoUIState.viewedKey(number, on: context) }

    func viewed(_ path: String, in files: PullRequestFiles, _ repo: RepoModel) -> PullRequestFiles.Viewed {
        files.viewed(path, in: repo.uiState.viewedFiles(of: viewedKey))
    }

    /// How many of the files the user has looked at.
    func viewedCount(in files: PullRequestFiles, _ repo: RepoModel) -> Int {
        let seen = repo.uiState.viewedFiles(of: viewedKey)
        return files.files.count { files.viewed($0.path, in: seen) == .yes }
    }

    /// Also tells the host, as long as it has the same commit. Whether it listens does not matter here.
    func toggleViewed(_ path: String, in files: PullRequestFiles, _ repo: RepoModel) {
        let isViewed = viewed(path, in: files, repo) != .yes
        repo.uiState.setViewed(path, isViewed ? files.blobs[path] : nil, of: viewedKey)
        repo.persistUIState()
        guard let item = detail?.pullRequest, item.source.sha == files.end, detail?.hasAccount == true else { return }
        // One after the other, so that the last click wins.
        viewedTask = Task { [previous = viewedTask] in
            await previous?.value
            try? await provider(repo, allowsPrompts: false).setViewed(isViewed, path, on: item)
        }
    }
}
