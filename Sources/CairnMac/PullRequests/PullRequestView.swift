import GitCore
import SwiftUI

/// The page of one pull request: what it is about, its checks and the conversation.
struct PullRequestView: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        VStack(spacing: 0) {
            PullRequestHeader(page: page, model: model)
            if page.detail != nil { PullRequestTabBar(page: page, model: model) }
            if let notice = page.notice, page.pullRequest != nil {
                SheetBanner(kind: .warning, message: notice.text) { PullRequestNoticeButton(notice: notice, model: model).controlSize(.small) }
                    .padding(Space.sm)
            }
            if let item = page.pullRequest, item.isAutoMergeOn, item.state == .open {
                SheetBanner(kind: .info, message: "Will merge when checks pass.") {
                    Button("Cancel Auto-Merge") { Task { await page.setAutoMerge(nil, item, model) } }
                        .controlSize(.small)
                        .disabled(page.isSending || !page.canMerge)
                }
                .padding(Space.sm)
            }
            if let failure = page.failure {
                SheetBanner(kind: .error, message: failure) {
                    Button("Dismiss") { page.failure = nil }.controlSize(.small)
                }
                .padding(Space.sm)
            }
            content
        }
        .environment(\.openURL, OpenURLAction { url in
            if let sha = Markdown.commit(in: url) {
                Task { await model.openCommit(sha, on: page.context) }
            } else {
                model.openInBrowser(url)
            }
            return .handled
        })
        // Here, so that git goes on while the user reads the conversation.
        .task(id: page.changesTask) { await page.loadChanges(model) }
        .gridArea("pullRequest", inset: 0)
    }

    @ViewBuilder
    private var content: some View {
        if page.detail != nil, page.tab != .conversation {
            PullRequestChangesView(page: page, model: model)
        } else if let detail = page.detail {
            HStack(spacing: 0) {
                PullRequestTimeline(detail: detail, page: page, model: model)
                Divider()
                PullRequestSide(detail: detail, page: page, model: model)
                    .frame(width: Layout.pullRequestSideWidth)
            }
        } else if let notice = page.notice {
            // The banner says it when there is a header for it.
            if page.pullRequest == nil {
                ContentUnavailableView {
                    Label("Couldn’t Load the Pull Request", systemImage: "arrow.triangle.pull")
                } description: {
                    Text(notice.text)
                } actions: {
                    PullRequestNoticeButton(notice: notice, model: model)
                    if case .message = notice { Button("Try Again") { page.refresh() } }
                }
                .zoomedEmptyState()
            } else { Spacer() }
        } else {
            LoadingPlaceholder("Loading Pull Request…")
        }
    }
}

struct PullRequestHeader: View {
    let page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Menu {
                ForEach(model.pullRequestPages.prefix(5)) { other in
                    Button(other.title) { model.openPullRequest(other) }
                        .disabled(other === page)
                }
            } label: {
                Label("Back", systemImage: "chevron.left")
            } primaryAction: {
                model.closePullRequest()
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .help("Go back. Hold to choose another pull request")
            .gridProbe("pullRequestBack", area: "pullRequest", edge: nil)

            if let item = page.pullRequest {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("\(item.title) \(Text(item.reference).fontWeight(.regular).foregroundStyle(.secondary))")
                        .font(.scaled(.title2).weight(.semibold))
                        .lineLimit(2)
                        .textSelection(.enabled)
                    HStack(spacing: Space.sm) {
                        PullRequestHeaderBadge(icon: item.stateIcon)
                        if let review = item.reviewIcon { PullRequestHeaderBadge(icon: review) }
                        let summary = summary(item)
                        Text(summary)
                            .font(.scaled(.callout))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(String(summary.characters))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: Space.sm)
            let isCheckingOut = model.preparingCheckout == page.number
            if page.isLoading || page.isSending || isCheckingOut {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
                    .accessibilityLabel(page.isSending ? "Sending" : isCheckingOut ? "Checking Out" : "Loading Pull Request")
            }
            if let item = page.pullRequest {
                PullRequestReviewButton(page: page, model: model)
                Button("Check Out") { Task { await model.checkOut(item, on: page.context) } }
                    .disabled(model.preparingCheckout != nil)
                    .help("Get \(item.sourceName) into a local branch, to build and test it")
                if page.canMerge {
                    Button("Merge…") { model.activeSheet = .mergePullRequest(page, item) }
                        .disabled(page.isSending)
                        .help(item.mergeState == .conflicts ? "It has conflicts with \(item.target.name)" : "Merge into \(item.target.name), or see what blocks it")
                }
                Button("Open in Browser") { model.openPullRequestInBrowser(item) }
                PullRequestActions(item: item, page: page, model: model)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func summary(_ item: PullRequest) -> AttributedString {
        let source = item.sourceName
        let commits = item.commitCount.map { "\($0) \($0 == 1 ? "commit" : "commits")" } ?? "commits"
        let verb = switch item.state {
        case .merged: "merged"
        case .closed: "wanted to merge"
        case .open, .draft: "wants to merge"
        }
        // The one who merged it can be someone else.
        let (start, end) = item.state == .merged ? ("\(commits) \(verb) into ", ", by \(item.author.shownName)")
            : ("\(item.author.shownName) \(verb) \(commits) into ", "")
        func branch(_ name: String) -> AttributedString {
            var name = AttributedString(name)
            name.foregroundColor = .primary
            name.inlinePresentationIntent = .stronglyEmphasized
            return name
        }
        return AttributedString(start) + branch(item.target.name) + AttributedString(" from ") + branch(source) + AttributedString(end)
    }
}

private struct PullRequestHeaderBadge: View {
    let icon: (name: String, color: Color, help: String)

    var body: some View {
        Label(icon.help, systemImage: icon.name)
            .font(.scaled(.caption).weight(.semibold))
            .foregroundStyle(icon.color)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(SemanticColor.badgeFill(for: icon.color), in: Capsule())
            .fixedSize()
    }
}

/// The "…" menu.
private struct PullRequestActions: View {
    let item: PullRequest
    let page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        // Without the host's answer an account may try, and the host refuses.
        let access = page.detail?.access, unknown = page.detail?.hasAccount == true && access == nil
        let isOpen = item.state == .open || item.state == .draft
        Menu {
            Button("Edit Title and Description…") { model.activeSheet = .editPullRequest(page, item) }
                .disabled(!(access?.canEdit ?? unknown))
            if isOpen {
                Button(item.state == .draft ? "Ready for Review" : "Mark as Draft") {
                    send { _ = try await $0.update(item, PullRequestChange(isDraft: item.state != .draft)) }
                }
                .disabled(!(access?.canEdit ?? unknown))
                Button("Close Pull Request") { send { try await $0.close(item.number) } }
                    .disabled(!(access?.canClose ?? unknown))
            } else if item.state == .closed {
                Button("Reopen") { send { try await $0.reopen(item.number) } }
                    .disabled(!(access?.canReopen ?? unknown))
            }
            Divider()
            Button("Check Out as Worktree…") { Task { await model.checkOut(item, on: page.context, asWorktree: true) } }
                .disabled(model.preparingCheckout != nil)
            Button("Copy Link") { model.copyToPasteboard(item.webURL.absoluteString) }
            Button("Refresh") { page.refresh() }
        } label: {
            Label("More Actions", systemImage: "ellipsis.circle")
        }
        .labelStyle(.iconOnly)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(page.isSending)
        .help("Edit, close and copy the link")
    }

    private func send(_ change: @escaping (any PullRequestProvider) async throws -> Void) {
        Task { await page.send(model, change) }
    }
}

/// Who and what belongs to it.
private struct PullRequestSide: View {
    let detail: PullRequestDetail
    let page: PullRequestPageModel
    let model: RepoModel
    @State private var isLinking = false
    @State private var workItem = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                section("Reviewers", isEmpty: detail.reviewers.isEmpty) {
                    ForEach(detail.reviewers) { reviewer in
                        HStack(spacing: Space.xs) {
                            person(reviewer.user, isTeam: reviewer.isTeam)
                            Spacer(minLength: 0)
                            let icon = reviewer.review?.icon ?? (name: "clock", color: SemanticColor.warning, word: "Waiting for review")
                            Image(systemName: icon.name)
                                .foregroundStyle(icon.color)
                                .help(icon.word)
                                .accessibilityLabel(icon.word)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Divider()
                if page.context.provider.hasAssignees {
                    section("Assignees", isEmpty: detail.pullRequest.assignees.isEmpty) {
                        ForEach(detail.pullRequest.assignees, id: \.self) { person($0) }
                    }
                    Divider()
                }
                section("Labels", isEmpty: detail.pullRequest.labels.isEmpty) {
                    ForEach(detail.pullRequest.labels, id: \.self) { label in
                        HStack(spacing: Space.xs) {
                            Circle()
                                .fill(UInt32(label.color, radix: 16).map { Color(light: $0, dark: $0) } ?? .secondary)
                                .frame(width: Space.sm, height: Space.sm)
                                .accessibilityHidden(true)
                            Text(label.name).lineLimit(1).help(label.name)
                        }
                    }
                }
                Divider()
                let linksWorkItems = page.context.provider.linksWorkItems
                section(linksWorkItems ? "Linked Work Items" : "Linked Issues", isEmpty: detail.issues.isEmpty) {
                    ForEach(detail.issues) { issue in
                        Link(destination: issue.webURL) {
                            Text("\(issue.reference) \(issue.title)").lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.link)
                        .linkLook()
                        .help(linksWorkItems ? "Open in the browser" : "Closed by the merge")
                    }
                }
                if linksWorkItems, detail.hasAccount {
                    Button("Link Work Item…") { isLinking = true }
                        .controlSize(.small)
                        .disabled(page.isSending)
                        .popover(isPresented: $isLinking, arrowEdge: .leading) { linkForm }
                }
            }
            .font(.scaled(.callout))
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var linkForm: some View {
        HStack(spacing: Space.sm) {
            TextField("Work item number", text: $workItem)
                .textFieldStyle(.roundedBorder)
                .onSubmit(link)
            Button("Link", action: link)
                .zoomedButtonStyle(.borderedProminent)
                .disabled(page.isSending || PullRequestIssue.number(workItem) == nil)
        }
        .padding(Space.md)
        .frame(width: Layout.sheetFieldWidth)
    }

    private func link() {
        guard let id = PullRequestIssue.number(workItem), !page.isSending else { return }
        isLinking = false
        // What went wrong is at the top of the page, and the number is still there.
        Task { if await page.send(model, { try await $0.linkIssue(id, to: detail.pullRequest) }) { workItem = "" } }
    }

    private func section(_ title: String, isEmpty: Bool, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if isEmpty { Text("None").foregroundStyle(.secondary) }
            }
            if !isEmpty { rows() }
        }
    }

    private func person(_ user: PullRequest.User, isTeam: Bool = false) -> some View {
        let name = user.shownName
        return HStack(spacing: Space.xs) {
            if isTeam {
                Image(systemName: "person.2").frame(width: Layout.avatarSize).accessibilityHidden(true)
            } else {
                AuthorAvatarView(name: name, email: user.avatarEmail(page.context.webURL))
            }
            Text(name).lineLimit(1).help(name)
        }
    }
}
