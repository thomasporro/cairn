import GitCore
import SwiftUI

/// "Review…" in the header of the page.
struct PullRequestReviewButton: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        if let detail = page.detail, !detail.verdicts.isEmpty {
            Button("Review…") { page.openReview(model) }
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
    /// Comments whose lines changed.
    @State private var outdated = 0

    var body: some View {
        let pending = page.pending(model)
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
                text: $page.reviewText, prompt: PullRequestReview.isComplete(page.verdict, body: "", hasComments: !pending.isEmpty) ? "Write a summary (optional)" : "Write a summary",
                context: page.context, rules: model.issueTrackerRules
            )
            if !pending.isEmpty {
                Label("\(pending.count) \(pending.count == 1 ? "comment" : "comments") on lines will be sent too", systemImage: "text.bubble")
                    .font(.scaled(.callout))
                if outdated > 0 {
                    Text("\(outdated) of them \(outdated == 1 ? "is" : "are") on lines that changed, and will be in the summary with the old lines.")
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                }
            }
            Picker("Review", selection: $page.verdict) {
                ForEach(detail.verdicts, id: \.self) { ZoomedControlLabel(title: $0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if detail.verdicts.count == 1 {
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
                    .disabled(page.isSending || !PullRequestReview.isComplete(page.verdict, body: page.reviewText, hasComments: !pending.isEmpty))
            }
        }
        .disabled(page.isSending)
        .task(id: [page.seen, page.changes?.head]) {
            outdated = (try? await page.place(pending, model)).map { pending.count - $0.count } ?? 0
        }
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
