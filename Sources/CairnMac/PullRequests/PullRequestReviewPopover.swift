import GitCore
import SwiftUI

/// "Review…" in the header of the page.
struct PullRequestReviewButton: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        if let detail = page.detail, !detail.verdicts.isEmpty {
            Button("Review…") { page.openReview() }
                .keyboardShortcut(.reviewPullRequest)
                .help(Shortcut.reviewPullRequest.help("Approve, request changes or comment"))
                .popover(isPresented: $page.isReviewing, arrowEdge: .bottom) {
                    PullRequestReviewPopover(page: page, model: model, detail: detail)
                }
        }
    }
}

private struct PullRequestReviewPopover: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel
    let detail: PullRequestDetail

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Review \(detail.pullRequest.reference)")
                .font(.scaled(.headline))
                .accessibilityAddTraits(.isHeader)
            if page.hasNewCommits {
                SheetBanner(kind: .warning, message: "New commits were pushed since you loaded the changes. Your review is for \(page.seen?.prefix(7) ?? "").") {
                    Button("Review New Changes") { page.showNewChanges() }.controlSize(.small)
                }
            }
            MarkdownEditor(
                text: $page.reviewText, prompt: page.verdict == .approve ? "Write a summary (optional)" : "Write a summary",
                context: page.context, rules: model.issueTrackerRules
            )
            Picker("Review", selection: $page.verdict) {
                ForEach(detail.verdicts, id: \.self) { ZoomedControlLabel(title: $0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if detail.isOwn {
                Text("You can’t approve your own pull request or request changes on it.")
                    .font(.scaled(.callout))
                    .foregroundStyle(.secondary)
            }
            if let failure = page.reviewFailure { SheetBanner(kind: .error, message: failure) }
            HStack {
                if page.isSending { ProgressView().controlSize(Zoom.controlSize(.small)).accessibilityLabel("Sending") }
                Spacer()
                Button("Submit Review") { Task { await page.sendReview(model) } }
                    .zoomedButtonStyle(.borderedProminent)
                    .keyboardShortcut(.sendComment)
                    .help(Shortcut.sendComment.help("Send the review"))
                    .disabled(page.isSending || !PullRequestReview.isComplete(page.verdict, body: page.reviewText))
            }
        }
        .disabled(page.isSending)
        .padding(Space.lg)
        .frame(width: Layout.sheetWidth)
    }
}

private extension PullRequestReview.Verdict {
    var title: String {
        switch self {
        case .comment: "Comment"
        case .approve: "Approve"
        case .requestChanges: "Request Changes"
        }
    }
}
