import Foundation

/// What the user may do. Only the host knows, and without its answer it refuses what is not allowed.
public struct PullRequestAccess: Hashable, Sendable {
    /// The user's own.
    public let login: String
    public let canEdit: Bool
    public let canClose: Bool
    public let canReopen: Bool
    public var canMerge = true
    public var canReviewOwn = false
}

/// An issue that the merge closes.
public struct PullRequestIssue: Identifiable, Hashable, Sendable {
    public let title: String
    public let reference: String
    public let webURL: URL
    public var id: URL { webURL }

    /// From "12" or "#12".
    public static func number(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingPrefix("#")).flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Everything on the page of a pull request.
public struct PullRequestDetail: Sendable {
    public enum Item: Identifiable, Hashable, Sendable {
        case event(PullRequestEvent)
        /// Pushed one after the other.
        case commits([PullRequestEvent])
        case thread(PullRequestThread)

        public var id: String {
            switch self {
            case .event(let event): event.id
            case .commits(let events): "commits \(events.first?.id ?? "")"
            case .thread(let thread): thread.id
            }
        }
    }

    public struct Reviewer: Identifiable, Hashable, Sendable {
        /// A team has only a name.
        public let user: PullRequest.User
        public let isTeam: Bool
        /// nil while the review is awaited.
        public let review: PullRequestEvent.Review?
        public var name: String { user.shownName }
        public var id: String { "\(isTeam) \(user.login)" }
    }

    public let pullRequest: PullRequest
    /// The conversation, the oldest first.
    public let items: [Item]
    public let reviewers: [Reviewer]
    public let checks: PullRequestChecks?
    /// Why `checks` lacks some or all.
    public let checksNotice: String?
    /// nil without an account, or when the host did not tell.
    public let access: PullRequestAccess?
    public let issues: [PullRequestIssue]
    public let hasAccount: Bool
    /// The commit of the user's own last review.
    public let reviewed: String?
    public let loaded: Date

    /// An answer this new is not asked for again when the page comes back on screen.
    public func isFresh(now: Date = .now) -> Bool { now < loaded + PullRequestList.cacheSeconds }

    /// `old` is what the page shows now.
    public static func load(_ number: Int, from provider: any PullRequestProvider, after old: PullRequestDetail? = nil, now: Date = .now) async throws -> PullRequestDetail {
        async let events = provider.timeline(number)
        // Only for an account, and the rest of a public pull request can be read without one.
        async let threads = provider.hasAccount || provider.context.provider == .azureDevOps ? provider.reviewThreads(number) : []
        async let access = provider.hasAccount ? provider.access(number) : nil
        async let issues = provider.hasAccount ? provider.issues(number) : []
        let pullRequest = try await provider.get(number)

        var checks: PullRequestChecks?, notice: String?
        do {
            checks = try await provider.checks(of: pullRequest)
            if checks?.isComplete == false { notice = "This token may not read all checks." }
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            if case PullRequestError.missingPermission = error {
                notice = "This token may not read the checks."
            } else {
                notice = "The checks could not be loaded."
                if old?.pullRequest.source.sha == pullRequest.source.sha { checks = old?.checks }
            }
        }
        let login = try await access?.login
        let reviewed = try await events.last { event in
            if case .review = event.kind { event.author.login == login && event.commit != nil } else { false }
        }?.commit
        return try await PullRequestDetail(
            pullRequest: pullRequest, items: items(events, threads), reviewers: reviewers(of: pullRequest, events), checks: checks, checksNotice: notice,
            access: access, issues: issues, hasAccount: provider.hasAccount, reviewed: reviewed, loaded: now
        )
    }

    /// The host's order stays, because a commit has the date it was made, not the date it was pushed.
    static func items(_ events: [PullRequestEvent], _ threads: [PullRequestThread]) -> [Item] {
        var waiting = threads.sorted { $0.created < $1.created }[...]
        var items: [Item] = [], commits: [PullRequestEvent] = []
        func endCommits() {
            if !commits.isEmpty { items.append(.commits(commits)) }
            commits = []
        }
        for event in events {
            if case .commit = event.kind { commits.append(event); continue }
            // A merge also closes.
            if event.kind == .close, case .event(let last) = items.last, case .merge = last.kind { continue }
            endCommits()
            while let thread = waiting.first, thread.created <= event.date {
                items.append(.thread(thread))
                waiting.removeFirst()
            }
            // Its comments are threads and tell more than "reviewed".
            if case .review(.commented, "") = event.kind { continue }
            items.append(.event(event))
        }
        endCommits()
        return items + waiting.map(Item.thread)
    }

    static func reviewers(of pullRequest: PullRequest, _ events: [PullRequestEvent]) -> [Reviewer] {
        if let known = pullRequest.reviewers { return known }
        var people: [PullRequest.User] = [], reviews: [String: PullRequestEvent.Review] = [:]
        for event in events {
            guard case .review(let review, _) = event.kind, event.author.login != pullRequest.author.login else { continue }
            let login = event.author.login
            if !people.contains(where: { $0.login == login }) { people.append(event.author) }
            // A comment after an approval does not take it back.
            if review != .commented || reviews[login] == nil { reviews[login] = review }
        }
        let requested = pullRequest.requestedReviewers.map(\.login)
        return (people + pullRequest.requestedReviewers.filter { user in !people.contains { $0.login == user.login } }).map {
            Reviewer(user: $0, isTeam: false, review: requested.contains($0.login) ? nil : reviews[$0.login])
        } + pullRequest.requestedTeams.map { Reviewer(user: .init(login: $0), isTeam: true, review: nil) }
    }

    /// What others wrote since `old`, as ids of `items`.
    public func news(since old: PullRequestDetail) -> [String] {
        func texts(_ detail: PullRequestDetail) -> [(item: String, text: String, author: String)] {
            detail.items.flatMap { item -> [(item: String, text: String, author: String)] in
                switch item {
                case .event(let event): event.isWritten ? [(item.id, event.id, event.author.login)] : []
                case .commits: []
                case .thread(let thread): thread.comments.map { (item.id, $0.id, $0.author.login) }
                }
            }
        }
        let known = Set(texts(old).map(\.text))
        var found: [String] = []
        for new in texts(self) where !known.contains(new.text) && new.author != access?.login && !found.contains(new.item) { found.append(new.item) }
        return found
    }
}

extension PullRequestChecks {
    /// The ones to look at first.
    public var sorted: [PullRequestCheck] {
        let order: [PullRequestCheck.State] = [.failing, .pending, .passing, .neutral]
        return order.flatMap { state in checks.filter { $0.state == state } }
    }

    /// "2 failing, 1 pending, 12 passing"
    public var summary: String {
        let words: [(PullRequestCheck.State, String)] = [(.failing, "failing"), (.pending, "pending"), (.passing, "passing"), (.neutral, "skipped")]
        let parts = words.compactMap { state, word in
            let count = checks.count { $0.state == state }
            return count == 0 ? nil : "\(count) \(word)"
        }
        return parts.isEmpty ? "No checks" : parts.joined(separator: ", ")
    }

    public var state: PullRequestCheck.State? {
        [.failing, .pending, .passing, .neutral].first { state in checks.contains { $0.state == state } }
    }
}

extension PullRequestCheck {
    /// nil while it runs.
    public var duration: String? {
        guard let started, let completed, completed > started else { return nil }
        return Duration.seconds(completed.timeIntervalSince(started)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2).locale(Locale(identifier: "en_US")))
    }
}

extension PullRequestThread {
    var created: Date { comments.first?.created ?? .distantPast }

    /// "App.swift:12", with the line it was written for when that one is gone.
    /// "" when it is about the whole pull request.
    public var place: String { "\(path)\((line ?? originalLine).map { ":\($0)" } ?? "")" }

    /// The last lines of the diff, which the first comment is about.
    public func diffLines(_ count: Int = 4) -> [TextDiffLine] {
        // The host leaves out the lines with the file names.
        (TextDiffCommand.parse("--- a\n+++ b\n\(diffHunk)\n").textDiff?.lines ?? []).filter { $0.type != .indicator }.suffix(count)
    }
}

extension PullRequestEvent {
    /// Someone wrote a text or gave a verdict: shown as a card and counted as new.
    public var isWritten: Bool {
        switch kind {
        case .comment, .review: true
        default: false
        }
    }

    /// Markdown.
    public var body: String {
        switch kind {
        case .comment(let body), .review(_, let body): body
        default: ""
        }
    }

    /// After the author's name: "approved these changes".
    public var sentence: String {
        switch kind {
        case .comment: "commented"
        case .review(.approved, _): "approved these changes"
        case .review(.changesRequested, _): "requested changes"
        case .review(.commented, _): "reviewed"
        case .review(.dismissed, _): "reviewed, and the review was dismissed"
        case .commit(_, let message): "pushed “\(message.prefix { $0 != "\n" })”"
        case .forcePush(let sha): "force-pushed\(sha.map { " \($0.prefix(7))" } ?? "")"
        case .label(let name, let isAdded): "\(isAdded ? "added" : "removed") the label \(name)"
        case .reviewRequest(let name, let isAdded): isAdded ? "requested a review from \(name)" : "removed the request to \(name)"
        case .assignment(let name, let isAdded): "\(isAdded ? "assigned" : "unassigned") \(name)"
        case .rename(let from, let to): "changed the title from “\(from)” to “\(to)”"
        case .merge(let sha): "merged this pull request\(sha.map { " as \($0.prefix(7))" } ?? "")"
        case .close: "closed this pull request"
        case .reopen: "reopened this pull request"
        case .draft(let isDraft): isDraft ? "marked this pull request as a draft" : "marked this pull request as ready for review"
        case .branchDeletion: "deleted the source branch"
        }
    }

    /// For VoiceOver.
    public var spokenDescription: String {
        let text = "\(author.shownName) \(sentence) \(date.formatted(.relative(presentation: .numeric, unitsStyle: .wide)))"
        return body.isEmpty ? text : "\(text): \(body)"
    }
}

/// The title and description while someone edits them.
public struct PullRequestText: Hashable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) { (self.title, self.body) = (title, body) }

    public init(_ pullRequest: PullRequest) {
        title = pullRequest.title
        // A host can answer with Windows line ends, which the editor does not keep.
        body = pullRequest.body.replacingOccurrences(of: "\r\n", with: "\n")
    }

    public var isValid: Bool { !title.allSatisfy(\.isWhitespace) }

    /// Only what differs from `opened`, so that a change someone else made to the other field stays. nil without a change.
    public func change(from opened: PullRequestText) -> PullRequestChange? {
        guard self != opened else { return nil }
        return PullRequestChange(title: title == opened.title ? nil : title, body: body == opened.body ? nil : body)
    }

    /// This change made to `latest`: a field the user left alone gets the latest text.
    public func moved(from opened: PullRequestText, to latest: PullRequestText) -> PullRequestText {
        var moved = self
        if title == opened.title { moved.title = latest.title }
        if body == opened.body { moved.body = latest.body }
        return moved
    }

    /// Someone else changed a field the user changed too, and to something else.
    public func conflicts(with latest: PullRequestText, opened: PullRequestText) -> Bool {
        conflicts(\.title, latest, opened) || conflicts(\.body, latest, opened)
    }

    /// Gives up only the fields in conflict: the user's other change stays.
    public func yielding(to latest: PullRequestText, opened: PullRequestText) -> PullRequestText {
        var result = moved(from: opened, to: latest)
        if conflicts(\.title, latest, opened) { result.title = latest.title }
        if conflicts(\.body, latest, opened) { result.body = latest.body }
        return result
    }

    private func conflicts(_ field: KeyPath<PullRequestText, String>, _ latest: PullRequestText, _ opened: PullRequestText) -> Bool {
        let mine = self[keyPath: field], theirs = latest[keyPath: field], old = opened[keyPath: field]
        return mine != old && theirs != old && theirs != mine
    }
}
