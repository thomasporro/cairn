import GitCore
import SwiftUI

/// A conversation on lines of the diff, with the lines above it unless it is shown below them.
struct PullRequestThreadView: View {
    let thread: PullRequestThread
    @Bindable var page: PullRequestPageModel
    let model: RepoModel
    var showsCode = true
    /// A resolved one is closed until the user opens it.
    @State private var isOpen: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen = !isShown } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: isShown ? "chevron.down" : "chevron.right").frame(width: Space.md)
                    if thread.place.isEmpty {
                        Text("Comment").fontWeight(.semibold)
                    } else if showsCode {
                        Text(thread.place).font(.scaled(.callout, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    } else {
                        Text(count).fontWeight(.semibold)
                    }
                    if thread.isOutdated { Text("Outdated").foregroundStyle(.secondary) }
                    if thread.isResolved { Text(thread.resolvedBy.map { "Resolved by \($0)" } ?? "Resolved").foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    if showsCode { Text(count).foregroundStyle(.secondary) }
                }
                .font(.scaled(.callout))
                .cardHeader()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isShown ? "Hide the comments" : "Show the comments")
            .accessibilityLabel("\(count)\(thread.place.isEmpty ? "" : " on \(thread.place)")\(thread.isOutdated ? ", outdated" : "")\(thread.isResolved ? ", resolved" : "")")
            .accessibilityValue(isShown ? "Expanded" : "Collapsed")

            if isShown {
                Divider()
                let code = showsCode ? thread.diffLines() : []
                if !code.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(code) { line in
                            Text("\(line.gutterSymbol) \(line.content)")
                                .font(.scaled(.callout, design: .monospaced))
                                .lineLimit(1)
                                .padding(.horizontal, Space.lg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(line.type == .added ? Surface.diffAddedFill : line.type == .deleted ? Surface.diffDeletedFill : .clear)
                        }
                    }
                    Divider()
                }
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(thread.comments) { comment in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                AuthorAvatarView(name: comment.author.shownName, email: comment.author.avatarEmail(page.context.webURL))
                                Text(comment.author.shownName).fontWeight(.semibold)
                                PullRequestDate(date: comment.created)
                            }
                            .font(.scaled(.callout))
                            MarkdownText(text: comment.body, context: page.context, rules: model.issueTrackerRules)
                        }
                    }
                    if page.detail?.hasAccount == true { answer }
                }
                .padding(Space.lg)
            }
        }
        .card()
    }

    private var count: String { "\(thread.comments.count) \(thread.comments.count == 1 ? "comment" : "comments")" }
    private var isShown: Bool { isOpen ?? !thread.isResolved }

    @ViewBuilder
    private var answer: some View {
        let resolve = Button(thread.isResolved ? "Unresolve" : "Resolve Conversation") {
            Task { if await page.setResolved(!thread.isResolved, thread, model) { isOpen = nil } }
        }
        if let text = page.replies[thread.id] {
            MarkdownEditor(
                text: Binding(get: { page.replies[thread.id] ?? "" }, set: { page.replies[thread.id] = $0 }),
                prompt: "Write a reply", context: page.context, rules: model.issueTrackerRules, submit: reply, focusesOnAppear: true
            )
            .disabled(page.isSending)
            HStack {
                resolve
                Spacer()
                Button("Cancel") { page.replies[thread.id] = nil }
                Button("Reply", action: reply)
                    .zoomedButtonStyle(.borderedProminent)
                    .disabled(text.allSatisfy(\.isWhitespace))
                    .help(Shortcut.sendComment.help("Send the reply"))
            }
            .controlSize(.small)
            .disabled(page.isSending)
        } else {
            HStack {
                Button("Reply…") { page.replies[thread.id] = "" }
                resolve
            }
            .controlSize(.small)
            .disabled(page.isSending)
        }
    }

    private func reply() { Task { await page.reply(to: thread, model) } }
}

/// The user's own comment that is not sent yet.
private struct PendingCommentView: View {
    let comment: PendingComment
    let isOutdated: Bool
    let page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Text("Pending")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(SemanticColor.warning)
                    .padding(.horizontal, Space.sm)
                    .background(SemanticColor.badgeFill(for: SemanticColor.warning), in: Capsule())
                    .help("Only you see it until you send your review")
                Text("Your comment on \(comment.lines)").foregroundStyle(.secondary)
                if isOutdated {
                    Text("Outdated").foregroundStyle(.secondary).help("These lines changed. The comment goes into the text of your review.")
                }
                Spacer(minLength: 0)
                Button("Edit") { page.edit(comment) }
                    .disabled(page.isWriting)
                    .help(page.isWriting ? "Finish the open comment first" : "Edit the comment")
                Button("Delete") { page.delete(comment, model) }
            }
            .font(.scaled(.callout))
            .controlSize(.small)
            .lineLimit(1)
            .cardHeader()
            Divider()
            VStack(alignment: .leading, spacing: Space.md) {
                if isOutdated { OutdatedCode(code: comment.code) }
                MarkdownText(text: comment.body, context: page.context, rules: model.issueTrackerRules)
            }
            .padding(Space.lg)
        }
        .card()
    }
}

private struct OutdatedCode: View {
    let code: String

    var body: some View {
        Text(code)
            .font(.scaled(.callout, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The box for a new comment, or to edit a pending one.
private struct LineCommentEditor: View {
    let draft: PendingComment
    let isOutdated: Bool
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        let pending = page.pending(model), isEdit = pending.contains { $0.id == draft.id }
        let isEmpty = page.draftText.allSatisfy(\.isWhitespace)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Text("Comment on \(draft.lines)").fontWeight(.semibold)
                if draft.side == .left { Text("before the change").foregroundStyle(.secondary) }
                if isOutdated { Text("Outdated").foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
            .font(.scaled(.callout))
            .cardHeader()
            Divider()
            VStack(alignment: .leading, spacing: Space.md) {
                if isOutdated { OutdatedCode(code: draft.code) }
                MarkdownEditor(
                    text: $page.draftText, prompt: "Write a comment", context: page.context, rules: model.issueTrackerRules,
                    submit: { page.addDraft(model) }, focusesOnAppear: true
                )
                HStack {
                    if draft.side == .right {
                        Button("Suggest Change") { page.suggestChange() }
                            .help("Put the lines into the comment, to change them there. The author can accept it on \(HostingAccount.displayName(for: page.context.provider)).")
                    }
                    Spacer()
                    Button("Cancel") { page.closeDraft() }
                    if !isEdit {
                        Button("Add Single Comment") { Task { await page.sendDraft(model) } }
                            .disabled(isEmpty || isOutdated)
                            .help("Send only this comment, now")
                    }
                    Button(isEdit ? "Save" : pending.isEmpty ? "Start a Review" : "Add to Review") { page.addDraft(model) }
                        .zoomedButtonStyle(.borderedProminent)
                        .disabled(isEmpty)
                        .help(Shortcut.sendComment.help(isEdit ? "Save the comment" : "Keep the comment until you send your review"))
                }
                .controlSize(.small)
            }
            .padding(Space.lg)
        }
        .card()
        .disabled(page.isSending)
    }
}

extension PullRequestPageModel {
    /// What the diff of one file shows between its lines. nil where comments make no sense.
    func lineComments(_ file: FileChange, in files: PullRequestFiles, range: PullRequestRange, _ repo: RepoModel) -> ((TextDiff) -> DiffLineComments)? {
        // One commit has other line numbers than the pull request.
        if case .commit = range { return nil }
        let isAll = range == .all
        return { [self] diff in
            let anchors = diff.anchors
            // The left side of "since the last review" is not the left side of the pull request.
            let placed = diff.place(threads.filter { $0.path == file.path && (isAll || $0.side == .right) })
            var lines = placed.lines.mapValues { $0.map(LineItem.thread) }, top = isAll ? placed.rest.map(LineItem.thread) : []
            var own = pending(repo).filter { $0.id != draft?.id }
            if let draft { own.append(draft) }
            var marked = Set<Int>()
            for comment in own where comment.path == file.path {
                let now = current( comment, in: files), isDraft = comment.id == draft?.id
                if let now, isAll || now.side == .right, let id = anchors[DiffAnchor(now.side, now.line)] {
                    lines[id, default: []].append(isDraft ? .draft(now, isOutdated: false) : .pending(now, isOutdated: false))
                    if isDraft { marked = diff.lineRange(now.side, now.startLine, now.line)?.ids ?? [id] }
                } else if isAll {
                    top.append(isDraft ? .draft(comment, isOutdated: now == nil) : .pending(comment, isOutdated: now == nil))
                }
            }
            let right = Set(diff.lines.filter { $0.type != .deleted }.map(\.id))
            let canComment = detail?.verdicts.isEmpty == false && !isSending
            return DiffLineComments(
                commentable: !canComment ? [] : isAll ? diff.commentable : diff.commentable.intersection(right),
                marked: marked, lines: Set(lines.keys), hasTop: !top.isEmpty, isWriting: isWriting,
                reach: { diff.lineRange(from: $0, to: $1)?.ids ?? [] },
                start: { first, last in
                    guard let lines = diff.lineRange(from: first, to: last), isAll || lines.side == .right else { return }
                    self.write(on: PendingComment(path: file.path, range: lines, commit: lines.side == .left ? files.start : files.end))
                },
                extend: { id in
                    guard let draft = self.draft, draft.path == file.path, let now = self.current( draft, in: files),
                          let first = anchors[DiffAnchor(now.side, now.startLine)], let lines = diff.lineRange(from: first, to: id) else {
                        if let lines = diff.lineRange(from: id, to: id) {
                            self.write(on: PendingComment(path: file.path, range: lines, commit: lines.side == .left ? files.start : files.end))
                        }
                        return
                    }
                    self.write(on: PendingComment(path: file.path, range: lines, commit: lines.side == .left ? files.start : files.end))
                },
                content: { id in AnyView(LineItemsView(items: id.map { lines[$0] ?? [] } ?? top, isTop: id == nil, page: self, model: repo)) }
            )
        }
    }
}

private enum LineItem: Identifiable {
    case thread(PullRequestThread)
    case pending(PendingComment, isOutdated: Bool)
    case draft(PendingComment, isOutdated: Bool)

    var id: String {
        switch self {
        case .thread(let thread): thread.id
        case .pending(let comment, _), .draft(let comment, _): comment.id.uuidString
        }
    }
}

private struct LineItemsView: View {
    let items: [LineItem]
    let isTop: Bool
    let page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(items) { item in
                switch item {
                case .thread(let thread): PullRequestThreadView(thread: thread, page: page, model: model, showsCode: isTop)
                case .pending(let comment, let isOutdated): PendingCommentView(comment: comment, isOutdated: isOutdated, page: page, model: model)
                case .draft(let comment, let isOutdated): LineCommentEditor(draft: comment, isOutdated: isOutdated, page: page, model: model)
                }
            }
        }
        .frame(maxWidth: Layout.pullRequestTextWidth, alignment: .leading)
    }
}
