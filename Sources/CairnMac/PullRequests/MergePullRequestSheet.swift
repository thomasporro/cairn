import GitCore
import SwiftUI

struct MergePullRequestSheet: View {
    let page: PullRequestPageModel
    /// As it was when the sheet opened: exactly this commit is merged.
    let item: PullRequest
    let model: RepoModel
    let onDismiss: () -> Void
    @State private var method: PullRequestMergeMethod?
    @State private var texts: [PullRequestMergeMethod: PullRequestMergeText] = [:]
    @State private var deletesBranch = false
    @State private var skipsRules = false
    @State private var confirmsSkip = false

    var body: some View {
        let options = page.mergeOptions, blockers = page.blockers(item)
        let onlyRules = blockers.allSatisfy(\.isRule)
        SheetShell(
            title: "Merge Pull Request", subtitle: "\(item.reference) \(item.title)", symbol: "arrow.triangle.merge", width: Layout.wideSheetWidth,
            gridArea: "mergePullRequestSheet", onCancel: page.isSending ? nil : onDismiss
        ) {
            SheetRefFlowCard(
                sourceLabel: "Source", sourceName: item.sourceName, sourceKind: .remoteBranch,
                targetLabel: "Into", targetName: item.target.name, targetKind: .remoteBranch
            )
            if let options {
                if page.hasNewCommits, !blockers.contains(where: { $0.kind == .newCommits }) {
                    SheetBanner(kind: .warning, message: "New commits were pushed since you looked at the changes.") {
                        Button("Review New Changes", action: review)
                    }
                }
                let pending = page.pending(model).count
                if pending > 0 {
                    SheetBanner(kind: .warning, message: "You have \(pending) \(pending == 1 ? "comment" : "comments") on lines that you did not send yet. Send your review before you merge.")
                }
                if !blockers.isEmpty { blockerRows(blockers, options) }
                if !options.methods.isEmpty { methodRows(options) }
                if let method, method.hasText { textFields(method) }
                let canSkip = options.canBypass && !blockers.isEmpty && onlyRules
                if canSkip || !item.isFromFork { SheetSection {
                    if !item.isFromFork {
                        SheetToggleRow(
                            "Delete source branch after merge",
                            subtitle: options.deletesBranch ? "This repository always does it."
                                : options.canAutoMerge && !options.deletesWithMerge && !blockers.isEmpty ? "Not with Merge When Checks Pass." : nil,
                            warning: stacked.map { "\($0) goes into this branch and may be closed." },
                            isOn: options.deletesBranch ? .constant(true) : $deletesBranch, disabled: options.deletesBranch
                        )
                    }
                    if canSkip {
                        if !item.isFromFork { SheetRowDivider() }
                        SheetToggleRow("Merge without waiting for requirements", subtitle: "Your account is allowed to skip the rules.", isOn: $skipsRules)
                    }
                } }
            } else if page.mergeFailure == nil {
                ProgressView("Asking if it can be merged…").frame(maxWidth: .infinity).padding(Space.lg)
            }
            if let failure = page.mergeFailure {
                SheetBanner(kind: .error, message: failure) {
                    if options == nil { Button("Retry") { Task { await page.loadMergeOptions(model) } } }
                }
            }
        } footer: {
            if page.isSending { ProgressView().controlSize(Zoom.controlSize(.small)).accessibilityLabel("Merging") }
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(page.isSending)
            if options?.canAutoMerge == true, !blockers.isEmpty, onlyRules, page.pullRequest?.isAutoMergeOn != true {
                Button("Merge When Checks Pass") { run { await page.setAutoMerge($0, item, model) } }
                    .buttonStyle(.secondaryGlass)
                    .disabled(!isReady)
                    .help("The host merges it as soon as nothing blocks it")
            }
            Button("Merge") { if blockers.isEmpty { merge() } else { confirmsSkip = true } }
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(!isReady || options == nil || !(blockers.isEmpty || (skipsRules && onlyRules)))
        }
        .disabled(page.isSending)
        .task {
            await page.loadMergeOptions(model)
            guard let options = page.mergeOptions, method == nil else { return }
            (method, texts) = (options.method(last: model.uiState.pullRequestMergeMethod), options.texts)
        }
        .confirmationDialog("Merge without required checks and reviews?", isPresented: $confirmsSkip) {
            Button("Merge Anyway", role: .destructive, action: merge)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(blockers.map(\.text).joined(separator: "\n"))
        }
    }

    private var isReady: Bool {
        guard !page.isSending, let method else { return false }
        return !method.hasText || texts[method]?.title.allSatisfy(\.isWhitespace) == false
    }

    /// Open pull requests that go into the source branch.
    private var stacked: String? {
        let all = model.pullRequests.open.filter { $0.target.name == item.source.name && !item.isFromFork }.map(\.reference)
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }

    private func review() {
        onDismiss()
        // Also when the page does not know them yet, or the changes were never opened.
        page.refresh()
        if page.seen == nil { page.tab = .files } else { page.showNewChanges() }
    }

    private func run(skips: Bool = false, _ send: @escaping (PullRequestMerge) async -> Bool) {
        guard let method, isReady else { return }
        let text = method.hasText ? texts[method] : nil
        Task {
            if await send(PullRequestMerge(
                method: method, sha: item.source.sha, title: text?.title, message: text?.message,
                deletesBranch: deletesBranch && !item.isFromFork, skipsRules: skips
            )) { onDismiss() }
        }
    }

    private func merge() { run(skips: skipsRules && !page.blockers(item).isEmpty) { await page.merge($0, item, deletesBranch: deletesBranch, model) } }

    private func blockerRows(_ blockers: [PullRequestBlocker], _ options: PullRequestMergeOptions) -> some View {
        SheetSection("It Can’t Be Merged Yet") {
            ForEach(Array(blockers.enumerated()), id: \.element) { index, blocker in
                if index > 0 { SheetRowDivider() }
                HStack(spacing: Space.sm) {
                    let icon = blocker.kind.icon
                    Image(systemName: icon.name).foregroundStyle(icon.color).frame(width: Layout.avatarSize).accessibilityHidden(true)
                    Text(blocker.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: Space.sm)
                    action(blocker, options).controlSize(.small)
                }
                .frame(minHeight: Space.xxl)
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)
            }
        }
    }

    @ViewBuilder
    private func action(_ blocker: PullRequestBlocker, _ options: PullRequestMergeOptions) -> some View {
        switch blocker.kind {
        case .behind where options.canUpdateBranch:
            Button("Update Branch") { Task { if await page.updateBranch(item, model) { onDismiss() } } }
                .help("Merge \(item.target.name) into the branch on the host. The checks start again.")
        case .newCommits: Button("Review New Changes", action: review)
        case .conflicts where !item.isFromFork || item.allowsEdits:
            Button("Check Out and Resolve") {
                onDismiss()
                Task { await model.checkOut(item, on: page.context, resolves: true) }
            }
            .help("Check out the branch and merge \(item.target.name) into it, to resolve the conflicts here")
        case .queue, .conflicts: Button("Open in Browser") { model.openPullRequestInBrowser(item) }
        case .draft where page.detail?.access?.canEdit != false:
            Button("Ready for Review") { Task { await page.markReady(item, model) } }
        case .unknown: Button("Check Again") { Task { await page.loadMergeOptions(model) } }
        default: EmptyView()
        }
    }

    private func methodRows(_ options: PullRequestMergeOptions) -> some View {
        SheetSection("Method") {
            Picker("Method", selection: $method) {
                ForEach(options.methods, id: \.self) { ZoomedControlLabel(title: $0.title).tag(Optional($0)) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.md)
        }
    }

    private func textFields(_ method: PullRequestMergeMethod) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            TextField("Commit title", text: Binding(get: { texts[method]?.title ?? "" }, set: { texts[method, default: .init(title: "", message: "")].title = $0 }))
                .textFieldStyle(.roundedBorder)
            TextEditor(text: Binding(get: { texts[method]?.message ?? "" }, set: { texts[method, default: .init(title: "", message: "")].message = $0 }))
                .font(.scaled(.body))
                .scrollContentBackground(.hidden)
                .padding(Space.xs)
                .frame(height: Layout.commitEditorMinHeight)
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
                .accessibilityLabel("Commit message")
        }
    }
}

extension PullRequestMergeMethod {
    var title: String {
        switch self {
        case .merge: "Create a Merge Commit"
        case .squash: "Squash and Merge"
        case .rebase: "Rebase and Merge"
        case .rebaseMerge: "Rebase and Create a Merge Commit"
        }
    }
}

@MainActor
private extension PullRequestBlocker.Kind {
    var icon: (name: String, color: Color) {
        switch self {
        case .permission, .rule: ("lock.fill", .secondary)
        case .queue: ("list.number", .secondary)
        case .unknown, .pendingChecks: ("clock.fill", SemanticColor.warning)
        case .newCommits, .behind: ("arrow.triangle.2.circlepath", SemanticColor.warning)
        case .draft: ("pencil.circle", .secondary)
        case .conflicts: ("exclamationmark.triangle.fill", SemanticColor.deleted)
        case .changesRequested: ("exclamationmark.bubble.fill", SemanticColor.deleted)
        case .approvals: ("person.crop.circle.badge.questionmark", SemanticColor.warning)
        case .failingChecks: ("xmark.circle.fill", SemanticColor.deleted)
        case .conversations: ("text.bubble", SemanticColor.warning)
        }
    }
}
