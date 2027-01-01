import Foundation

/// A pull request (merge request on GitLab), the same on every host.
public struct PullRequest: Identifiable, Hashable, Sendable {
    public enum State: Sendable { case open, draft, merged, closed }
    public enum ReviewDecision: Sendable { case approved, changesRequested, reviewRequired, notRequired }
    public enum MergeState: Sendable { case clean, conflicts, blocked, behind, unknown }

    public struct User: Hashable, Sendable {
        /// Tells people apart. On Azure DevOps an id, which nobody should see.
        public let login: String
        public var name: String?
        public var avatarURL: URL?
        /// Where the host has pictures by email.
        public var email: String?
        public var shownName: String { name ?? login }
    }

    public struct Label: Hashable, Sendable {
        public let name: String
        /// Six hex digits, without `#`.
        public let color: String
    }

    public struct Branch: Hashable, Sendable {
        public let name: String
        public let sha: String
        /// `owner/name`. nil when the fork was deleted.
        public let repository: String?
    }

    public let number: Int
    /// The host's own id, for calls that do not take the number.
    let hostID: String
    public let title: String
    /// Markdown.
    public let body: String
    public let author: User
    public let state: State
    /// In a fork, `source.repository` differs from `target.repository`.
    public let source: Branch
    public let target: Branch
    public let created: Date
    public let updated: Date
    /// When it was closed or merged.
    public let closed: Date?
    public let labels: [Label]
    public let assignees: [User]
    public let requestedReviewers: [User]
    public let requestedTeams: [String]
    /// nil when the host did not tell, as without an account.
    public internal(set) var reviewDecision: ReviewDecision?
    public internal(set) var mergeState: MergeState
    /// All checks of the last commit together. nil when it has none, or when the host did not tell.
    public internal(set) var checks: PullRequestCheck.State?
    /// nil in a list.
    public internal(set) var commitCount: Int?
    public let webURL: URL
    /// The host merges it as soon as it can.
    public internal(set) var isAutoMergeOn = false
    /// People who can push to the target may also push to the fork. False in a list.
    public internal(set) var allowsEdits = false
    /// With their votes, where the host keeps them. nil when they have to come from the conversation.
    var reviewers: [PullRequestDetail.Reviewer]?

    public var id: Int { number }
    /// As people write it.
    public var reference: String { "#\(number)" }
    public var isFromFork: Bool { source.repository != target.repository }
}

/// Which pull requests a list has.
public enum PullRequestFilter: Sendable {
    case all, mine, reviewRequested, assigned, draft

    /// The filter is about the user, so it needs an account.
    var needsLogin: Bool { [.mine, .reviewRequested, .assigned].contains(self) }

    /// `login` is the user's own.
    func includes(_ item: PullRequest, login: String?) -> Bool {
        switch self {
        case .all: true
        case .mine: item.author.login == login
        // shortcut: a request to one of my teams is not found, that needs GitHub's search.
        case .reviewRequested: item.requestedReviewers.contains { $0.login == login }
        case .assigned: item.assignees.contains { $0.login == login }
        case .draft: item.state == .draft
        }
    }
}

public struct NewPullRequest: Sendable {
    public var title: String
    public var body: String
    public var source: String
    public var target: String
    public var isDraft: Bool

    public init(title: String, body: String, source: String, target: String, isDraft: Bool = false) {
        self.title = title
        self.body = body
        self.source = source
        self.target = target
        self.isDraft = isDraft
    }
}

/// What to change in a pull request. nil leaves a field as it is.
public struct PullRequestChange: Sendable {
    public var title: String?
    public var body: String?
    public var isDraft: Bool?
    /// Logins. Teams stay as they are.
    public var reviewers: [String]?
    public var assignees: [String]?
    public var labels: [String]?

    public init(
        title: String? = nil, body: String? = nil, isDraft: Bool? = nil, reviewers: [String]? = nil, assignees: [String]? = nil, labels: [String]? = nil
    ) {
        self.title = title
        self.body = body
        self.isDraft = isDraft
        self.reviewers = reviewers
        self.assignees = assignees
        self.labels = labels
    }
}

public struct PullRequestCheck: Hashable, Sendable {
    /// `neutral` neither passes nor fails, such as a skipped check.
    public enum State: Sendable { case pending, passing, failing, neutral }
    public let name: String
    public let state: State
    public let url: URL?
    public let started: Date?
    public let completed: Date?
}

public struct PullRequestChecks: Hashable, Sendable {
    public let checks: [PullRequestCheck]
    /// False when the token may not read all of them, so that nobody takes the rest for all.
    public let isComplete: Bool
}

public struct PullRequestEvent: Identifiable, Hashable, Sendable {
    public enum Review: Sendable { case approved, changesRequested, commented, dismissed }
    public enum Kind: Hashable, Sendable {
        case comment(body: String)
        case review(Review, body: String)
        case commit(sha: String, message: String)
        case forcePush(sha: String?)
        case label(String, isAdded: Bool)
        /// A login, or the name of a team.
        case reviewRequest(String, isAdded: Bool)
        case assignment(String, isAdded: Bool)
        case rename(from: String, to: String)
        case merge(sha: String?)
        case close
        case reopen
        case draft(Bool)
        case branchDeletion
    }
    public let id: String
    public let kind: Kind
    /// A commit has the author's name only.
    public let author: PullRequest.User
    public let date: Date
    public let webURL: URL?
    /// The one a review is about.
    public var commit: String?
}

/// A conversation on a line of the diff.
public struct PullRequestThread: Identifiable, Hashable, Sendable {
    public enum Side: String, Codable, Sendable { case left = "LEFT", right = "RIGHT" }
    public struct Comment: Identifiable, Hashable, Sendable {
        public let id: String
        public let body: String
        public let author: PullRequest.User
        public let created: Date
        public let webURL: URL?
    }
    public let id: String
    public let path: String
    public let side: Side
    /// The last line, in the file on `side`. nil when it is outdated or on the whole file.
    public let line: Int?
    public let startLine: Int?
    /// The line when the thread was made, with the diff around it.
    public let originalLine: Int?
    public let diffHunk: String
    public let isResolved: Bool
    public let isOutdated: Bool
    public let comments: [Comment]
    public var resolvedBy: String?
}

public struct PullRequestReview: Sendable {
    public enum Verdict: Sendable { case comment, approve, requestChanges }
    public struct LineComment: Sendable {
        public var path: String
        public var body: String
        public var side: PullRequestThread.Side
        public var line: Int
        public var startLine: Int?

        public init(path: String, body: String, side: PullRequestThread.Side, line: Int, startLine: Int? = nil) {
            self.path = path
            self.body = body
            self.side = side
            self.line = line
            self.startLine = startLine
        }
    }
    public var verdict: Verdict
    public var body: String
    /// The commit the reviewer saw.
    public var sha: String
    public var comments: [LineComment]

    public init(verdict: Verdict, body: String, sha: String, comments: [LineComment] = []) {
        self.verdict = verdict
        self.body = body
        self.sha = sha
        self.comments = comments
    }
}

public enum PullRequestMergeMethod: String, Sendable {
    case merge, squash, rebase
    /// Both: the commits on top of the target, then a merge commit.
    case rebaseMerge
}

public struct PullRequestMergeOptions: Hashable, Sendable {
    /// What the repository allows.
    public let methods: [PullRequestMergeMethod]
    public let preferred: PullRequestMergeMethod?
    /// The repository deletes the source branch after a merge.
    public let deletesBranch: Bool
    public let state: PullRequest.MergeState
    public let canBypass: Bool
    /// The last commit the host has.
    public var head = ""
    public var canMerge = true
    public var canAutoMerge = false
    public var canUpdateBranch = false
    public var usesQueue = false
    public var reviewDecision: PullRequest.ReviewDecision?
    /// nil when the host did not tell.
    public var rules: PullRequestMergeRules?
    /// What the host would write.
    public var texts: [PullRequestMergeMethod: PullRequestMergeText] = [:]
    /// What is not met yet, from a host that says it. nil when Cairn has to find out from the rules.
    public var unmet: [PullRequestBlocker]?
    /// The host deletes the source branch itself when the merge asks for it, also later with auto-merge.
    public var deletesWithMerge = false
}

public struct PullRequestMerge: Sendable {
    public var method: PullRequestMergeMethod
    /// The commit the user saw: a newer one stops the merge with `.conflict`.
    public var sha: String
    /// nil for the host's own words.
    public var title: String?
    public var message: String?
    /// For hosts with `deletesWithMerge`.
    public var deletesBranch: Bool
    /// The user chose to merge although rules are not met. GitHub needs no word for it.
    public var skipsRules: Bool

    public init(
        method: PullRequestMergeMethod, sha: String, title: String? = nil, message: String? = nil, deletesBranch: Bool = false, skipsRules: Bool = false
    ) {
        self.method = method
        self.sha = sha
        self.title = title
        self.message = message
        self.deletesBranch = deletesBranch
        self.skipsRules = skipsRules
    }
}
