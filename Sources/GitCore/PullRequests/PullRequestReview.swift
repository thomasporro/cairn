import Foundation

extension PullRequestReview {
    /// GitHub wants a text to request changes, and a text or comments on lines to comment.
    public static func isComplete(_ verdict: Verdict, body: String, hasComments: Bool = false) -> Bool {
        verdict == .approve || (verdict == .comment && hasComments) || !body.allSatisfy(\.isWhitespace)
    }
}

/// The first `sent` comments are on the host, and the rest of the review is not.
public struct PartlySentReview: Error, Sendable {
    public let sent: Int
    public let reason: any Error
}

extension PullRequestReview.Verdict {
    /// "Approved #123"
    public var done: String {
        switch self {
        case .comment: "Commented on"
        case .approve: "Approved"
        case .requestChanges: "Requested changes on"
        }
    }
}

extension PullRequestDetail {
    /// Empty when nobody can review it from here. GitHub lets authors only comment on their own.
    public var verdicts: [PullRequestReview.Verdict] {
        guard hasAccount, pullRequest.state == .open || pullRequest.state == .draft else { return [] }
        return isOwn && access?.canReviewOwn != true ? [.comment] : [.comment, .approve, .requestChanges]
    }

    public var isOwn: Bool { access?.login == pullRequest.author.login }
}

extension PullRequestChanges {
    /// The newest commit known. Git can have fetched a push the host's last answer did not have yet.
    public static func latest(host: String, fetched: PullRequestChanges?) -> String {
        guard let fetched, fetched.commits.dropFirst().contains(where: { $0.id == host }) else { return host }
        return fetched.head
    }
}
