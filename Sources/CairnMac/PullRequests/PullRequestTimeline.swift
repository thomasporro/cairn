import GitCore
import SwiftUI

/// Checks, description, conversation and the field for a new comment.
struct PullRequestTimeline: View {
    let detail: PullRequestDetail
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.lg) {
                    PullRequestChecksView(detail: detail)
                    let item = detail.pullRequest
                    PullRequestCard(login: item.author.login, sentence: "opened this pull request", date: item.created, webURL: item.webURL, context: page.context, hasContent: true) {
                        if item.body.allSatisfy(\.isWhitespace) {
                            Text("No description").foregroundStyle(.secondary)
                        } else {
                            MarkdownText(text: item.body, context: page.context, rules: model.issueTrackerRules)
                        }
                    }
                    ForEach(detail.items) { row($0).id($0.id) }
                    comment
                }
                .padding(Space.lg)
                .frame(maxWidth: Layout.pullRequestTextWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .overlay(alignment: .bottom) {
                if let first = page.news.first {
                    Button {
                        withAnimation { scroll.scrollTo(first, anchor: .top) }
                        page.news = []
                    } label: {
                        Label("\(page.news.count) New", systemImage: "arrow.down")
                    }
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .padding(Space.md)
                    .help("Show what others wrote")
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: PullRequestDetail.Item) -> some View {
        switch item {
        case .event(let event) where event.isWritten:
            PullRequestCard(
                login: event.author.login, sentence: event.sentence, date: event.date, webURL: event.webURL, context: page.context,
                hasContent: !event.body.isEmpty, icon: icon(event)
            ) {
                MarkdownText(text: event.body, context: page.context, rules: model.issueTrackerRules)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(event.spokenDescription)
        case .event(let event):
            PullRequestLine(symbol: symbol(event), text: "\(event.author.login) \(event.sentence)", date: event.date, sha: sha(event))
        case .commits(let commits):
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(commits) { commit in
                    PullRequestLine(symbol: "smallcircle.filled.circle", text: "\(commit.author.login) \(commit.sentence)", date: nil, sha: sha(commit))
                }
            }
        case .thread(let thread): PullRequestThreadView(thread: thread, page: page, model: model)
        }
    }

    private func icon(_ event: PullRequestEvent) -> (name: String, color: Color, word: String)? {
        guard case .review(let review, _) = event.kind else { return nil }
        return review.icon
    }

    private func symbol(_ event: PullRequestEvent) -> String {
        switch event.kind {
        case .label: "tag"
        case .reviewRequest: "eye"
        case .assignment: "person"
        case .rename: "pencil"
        case .merge: "arrow.triangle.merge"
        case .close: "xmark.circle"
        case .reopen: "arrow.triangle.pull"
        case .draft: "pencil.circle"
        case .branchDeletion: "trash"
        case .forcePush: "arrow.up.circle"
        case .comment, .review, .commit: "smallcircle.filled.circle"
        }
    }

    private func sha(_ event: PullRequestEvent) -> String? {
        switch event.kind {
        case .commit(let sha, _): sha
        case .forcePush(let sha), .merge(let sha): sha
        default: nil
        }
    }

    @ViewBuilder
    private var comment: some View {
        if detail.hasAccount {
            VStack(alignment: .trailing, spacing: Space.sm) {
                Text("Add a Comment")
                    .font(.scaled(.title3).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                MarkdownEditor(text: $page.comment, prompt: "Write a comment", context: page.context, rules: model.issueTrackerRules, submit: send)
                    .disabled(page.isSending)
                Button("Comment", action: send)
                    .zoomedButtonStyle(.borderedProminent)
                    .disabled(page.isSending || page.comment.allSatisfy(\.isWhitespace))
                    .help(Shortcut.sendComment.help("Send the comment"))
            }
        } else {
            let notice = PullRequestNotice.connect(HostingAccount(provider: page.context.provider, host: page.context.webServer))
            SheetBanner(kind: .info, message: "Connect your \(HostingAccount.displayName(for: page.context.provider)) account to write a comment.") {
                PullRequestNoticeButton(notice: notice, model: model).controlSize(.small)
            }
        }
    }

    private func send() { Task { await page.sendComment(model) } }
}

/// Someone's text or verdict.
private struct PullRequestCard<Content: View>: View {
    let login: String
    let sentence: String
    let date: Date
    let webURL: URL?
    let context: GitHostingContext
    let hasContent: Bool
    var icon: (name: String, color: Color, word: String)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                AuthorAvatarView(name: login, email: PullRequest.avatarEmail(login, context.webURL))
                Text(login).fontWeight(.semibold)
                if let icon { Image(systemName: icon.name).foregroundStyle(icon.color).accessibilityHidden(true) }
                Text(sentence).foregroundStyle(.secondary)
                PullRequestDate(date: date)
                Spacer(minLength: 0)
            }
            .font(.scaled(.callout))
            .lineLimit(1)
            .cardHeader()
            if hasContent {
                Divider()
                content.padding(Space.lg).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card()
        .contextMenu {
            if let webURL { Link("Open in Browser", destination: webURL) }
        }
    }
}

private extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return background(Surface.editor).clipShape(shape).overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    /// The bar at the top of a card: who or where, apart from what they wrote.
    func cardHeader() -> some View {
        padding(.horizontal, Space.lg).padding(.vertical, Space.sm).background(Surface.sheetSectionFill)
    }
}

private struct PullRequestDate: View {
    let date: Date

    var body: some View {
        Text(date, format: .relative(presentation: .numeric))
            .foregroundStyle(.secondary)
            .help(date.formatted(date: .long, time: .shortened))
    }
}

/// Something that happened, in one line.
private struct PullRequestLine: View {
    let symbol: String
    let text: String
    let date: Date?
    let sha: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: Layout.avatarSize)
                .accessibilityHidden(true)
            Text(text).lineLimit(1).truncationMode(.tail).help(text)
            if let date { PullRequestDate(date: date).lineLimit(1) }
            Spacer(minLength: 0)
            if let sha, let url = URL(string: "\(Markdown.commitScheme):\(sha)") {
                Button(String(sha.prefix(7))) { openURL(url) }
                    .buttonStyle(.plain)
                    .font(.scaled(.callout, design: .monospaced))
                    .linkLook()
                    .help("Show the commit")
                    .accessibilityLabel("Show commit \(sha.prefix(7))")
            }
        }
        .font(.scaled(.callout))
        .padding(.horizontal, Space.lg)
    }
}

/// Comments on lines of the diff.
private struct PullRequestThreadView: View {
    let thread: PullRequestThread
    let page: PullRequestPageModel
    let model: RepoModel
    /// A resolved one is closed until the user opens it.
    @State private var isOpen: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen = !isShown } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: isShown ? "chevron.down" : "chevron.right").frame(width: Space.md)
                    Text(thread.place).font(.scaled(.callout, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    if thread.isOutdated { Text("Outdated").foregroundStyle(.secondary) }
                    if thread.isResolved { Text("Resolved").foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    Text("\(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")").foregroundStyle(.secondary)
                }
                .font(.scaled(.callout))
                .cardHeader()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isShown ? "Hide the comments" : "Show the comments")

            if isShown {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(thread.diffLines()) { line in
                        Text("\(line.gutterSymbol) \(line.content)")
                            .font(.scaled(.callout, design: .monospaced))
                            .lineLimit(1)
                            .padding(.horizontal, Space.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(line.type == .added ? Surface.diffAddedFill : line.type == .deleted ? Surface.diffDeletedFill : .clear)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(thread.comments) { comment in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                AuthorAvatarView(name: comment.author.login, email: PullRequest.avatarEmail(comment.author.login, page.context.webURL))
                                Text(comment.author.login).fontWeight(.semibold)
                                PullRequestDate(date: comment.created)
                            }
                            .font(.scaled(.callout))
                            MarkdownText(text: comment.body, context: page.context, rules: model.issueTrackerRules)
                        }
                    }
                }
                .padding(Space.lg)
            }
        }
        .card()
    }

    private var isShown: Bool { isOpen ?? !thread.isResolved }
}

/// "2 failing, 1 pending, 12 passing", and a row for each when opened.
private struct PullRequestChecksView: View {
    let detail: PullRequestDetail
    /// Open while something failed, until the user chooses.
    @State private var isOpen: Bool?

    var body: some View {
        if let checks = detail.checks, !checks.checks.isEmpty {
            let isShown = isOpen ?? (checks.state == .failing)
            VStack(alignment: .leading, spacing: Space.sm) {
                Button { isOpen = !isShown } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: isShown ? "chevron.down" : "chevron.right").frame(width: Space.md)
                        if let icon = checks.state?.icon { Image(systemName: icon.name).foregroundStyle(icon.color).accessibilityHidden(true) }
                        Text("Checks").fontWeight(.semibold)
                        Text(checks.summary).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isShown ? "Hide the checks" : "Show the checks")
                if isShown {
                    let sorted = checks.sorted
                    // Two checks can have the same name.
                    ForEach(sorted.indices, id: \.self) { row(sorted[$0]) }
                }
                if let notice = detail.checksNotice { Text(notice).foregroundStyle(.secondary) }
            }
            .font(.scaled(.callout))
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .card()
        } else if let notice = detail.checksNotice {
            Label(notice, systemImage: "info.circle").font(.scaled(.callout)).foregroundStyle(.secondary)
        }
    }

    private func row(_ check: PullRequestCheck) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: check.state.icon.name).foregroundStyle(check.state.icon.color).accessibilityHidden(true)
            Text(check.name).lineLimit(1).help(check.name)
            Text(check.state.icon.word).foregroundStyle(.secondary)
            if let duration = check.duration { Text(duration).foregroundStyle(.secondary).monospacedDigit() }
            Spacer(minLength: 0)
            if let url = check.url {
                Link("Details", destination: url)
                    .buttonStyle(.link)
                    .linkLook()
                    .help("Open the log in the browser")
                    .accessibilityLabel("Details of \(check.name)")
            }
        }
        .padding(.leading, Space.lg)
    }
}
