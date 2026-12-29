import GitCore
import SwiftUI

/// "#123" on the branch or commit of an open pull request.
struct PullRequestBadge: View {
    let item: PullRequest
    /// On the accent color of a selected sidebar row.
    var isOnAccent = false

    var body: some View {
        Text(item.reference)
            .font(.scaled(.caption).weight(.medium).monospacedDigit())
            .fixedSize()
            .foregroundStyle(isOnAccent ? Palette.onAccent : .primary)
            .padding(.horizontal, Space.xs)
            .background(isOnAccent ? Palette.onAccent.opacity(0.22) : Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .help("Pull request \(item.reference): \(item.title)")
            .accessibilityLabel("Pull request \(item.number)")
    }
}

@MainActor
extension PullRequest {
    var stateIcon: (name: String, color: Color, help: String) {
        switch state {
        case .open: ("arrow.triangle.pull", SemanticColor.added, "Open")
        case .draft: ("pencil.circle", .secondary, "Draft")
        case .merged: ("arrow.triangle.merge", Palette.accentText, "Merged")
        case .closed: ("xmark.circle", SemanticColor.deleted, "Closed")
        }
    }

    var checksIcon: (name: String, color: Color, help: String)? {
        guard let checks, let help = checks.description else { return nil }
        return switch checks {
        case .pending: ("clock.fill", SemanticColor.warning, help)
        case .failing: ("xmark.circle.fill", SemanticColor.deleted, help)
        case .passing, .neutral: ("checkmark.circle.fill", SemanticColor.added, help)
        }
    }

    var reviewIcon: (name: String, color: Color, help: String)? {
        guard let reviewDecision, let help = reviewDecision.description else { return nil }
        return reviewDecision == .approved
            ? ("hand.thumbsup.fill", SemanticColor.added, help) : ("exclamationmark.bubble.fill", SemanticColor.deleted, help)
    }

    /// `AuthorAvatarView` finds pictures by email, and GitHub has one for each login.
    /// shortcut: initials on every other host, use `author.avatarURL` when the next one comes (S-106).
    var avatarEmail: String { Self.avatarEmail(author.login, webURL) }

    static func avatarEmail(_ login: String, _ server: URL) -> String {
        server.host() == "github.com" ? "\(login)@users.noreply.github.com" : ""
    }
}

@MainActor
extension PullRequestCheck.State {
    var icon: (name: String, color: Color, word: String) {
        switch self {
        case .failing: ("xmark.circle.fill", SemanticColor.deleted, "Failing")
        case .pending: ("clock.fill", SemanticColor.warning, "Pending")
        case .passing: ("checkmark.circle.fill", SemanticColor.added, "Passing")
        case .neutral: ("minus.circle", .secondary, "Skipped")
        }
    }
}

@MainActor
extension PullRequestEvent.Review {
    var icon: (name: String, color: Color, word: String) {
        switch self {
        case .approved: ("hand.thumbsup.fill", SemanticColor.added, "Approved")
        case .changesRequested: ("exclamationmark.bubble.fill", SemanticColor.deleted, "Requested changes")
        case .commented: ("text.bubble", .secondary, "Commented")
        case .dismissed: ("xmark.bubble", .secondary, "Review dismissed")
        }
    }
}
