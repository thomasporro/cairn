import GitCore
import SwiftUI

/// The tabs of the page, and what belongs to the open one.
struct PullRequestTabBar: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        HStack(spacing: Space.md) {
            Picker("Pull request", selection: $page.tab) {
                ForEach(PullRequestTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .zoomDrawn()
            .help("Switch between Conversation (⌥⌘1), Commits (⌥⌘2) and Files (⌥⌘3)")

            if page.tab == .files, let changes = page.changes {
                PullRequestRangeMenu(page: page, changes: changes)
            }
            Spacer(minLength: 0)
            if page.tab == .files, let files = page.files[page.range], !files.files.isEmpty {
                ViewThatFits(in: .horizontal) {
                    totals(files, showsViewed: true)
                    totals(files, showsViewed: false)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            if page.tab == .commits, let changes = page.changes {
                Text("\(changes.commits.count) \(changes.commits.count == 1 ? "commit" : "commits")")
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if page.isLoadingChanges, page.changes != nil {
                ProgressView().controlSize(Zoom.controlSize(.small)).accessibilityLabel("Getting the changes")
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(height: Layout.commitHeaderHeight)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func totals(_ files: PullRequestFiles, showsViewed: Bool) -> some View {
        HStack(spacing: Space.md) {
            if showsViewed, page.range.hasViewed {
                Text("\(page.viewedCount(in: files, model)) of \(files.files.count) viewed")
            }
            Text("\(files.files.count) \(files.files.count == 1 ? "file" : "files") changed")
            DiffStatLabel(added: files.stat.added, deleted: files.stat.deleted)
        }
        .font(.scaled(.caption).monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}

private extension PullRequestRange {
    /// One commit is not the whole change of a file.
    var hasViewed: Bool { if case .commit = self { false } else { true } }
}

/// Which commits the Files tab compares.
private struct PullRequestRangeMenu: View {
    @Bindable var page: PullRequestPageModel
    let changes: PullRequestChanges

    var body: some View {
        Menu {
            Picker("Commits to compare", selection: $page.range) {
                Text("All Changes").tag(PullRequestRange.all)
                if let reviewed = page.detail?.reviewed, reviewed != changes.head {
                    Text("Changes Since Last Review").tag(PullRequestRange.sinceReview(reviewed))
                }
                if case .sinceReview(let sha) = page.range, sha != page.detail?.reviewed { Text("New Changes").tag(page.range) }
                Divider()
                ForEach(changes.commits) { commit in
                    Text("\(commit.shortSHA)  \(commit.subject)").tag(PullRequestRange.commit(commit.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            ZoomedControlLabel(title: title)
        }
        .controlSize(.small)
        .fixedSize()
        .help("Choose all changes or those of one commit")
        .accessibilityLabel("Commits to compare: \(title)")
    }

    private var title: String {
        switch page.range {
        case .all: "All Changes"
        case .sinceReview(let sha): sha == page.detail?.reviewed ? "Changes Since Last Review" : "New Changes"
        case .commit(let sha): "Commit \(sha.prefix(8))"
        }
    }
}

/// The Commits and Files tabs, with what to show until git has the commits.
struct PullRequestChangesView: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel

    var body: some View {
        VStack(spacing: 0) {
            if let changes = page.changes {
                if let failure = page.changesFailure {
                    SheetBanner(kind: .warning, message: "Couldn’t get the latest changes. \(failure)") {
                        Button("Retry") { page.getChanges() }.controlSize(.small)
                    }
                    .padding(Space.sm)
                } else if changes.isOutdated, !page.isLoadingChanges {
                    SheetBanner(kind: .info, message: "The pull request changed, showing \(changes.head.prefix(7)).") {
                        Button("Refresh") {
                            page.refresh()
                            page.getChanges()
                        }
                        .controlSize(.small)
                    }
                    .padding(Space.sm)
                }
                if page.tab == .commits { PullRequestCommitsView(page: page, model: model, changes: changes) }
                else { PullRequestFilesView(page: page, model: model, range: page.range) }
            } else if let failure = page.changesFailure {
                ContentUnavailableView {
                    Label("Couldn’t Get the Changes", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure).textSelection(.enabled)
                } actions: {
                    Button("Retry") { page.getChanges() }
                }
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if page.isChangesStopped {
                ContentUnavailableView {
                    Label("Changes Not Loaded", systemImage: "arrow.down.circle")
                } actions: {
                    Button("Get Changes") { page.getChanges() }
                }
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: Space.md) {
                    ProgressView("Getting the changes from \(PullRequestChanges.remote(of: page.context, in: model.remotes)?.name ?? "the host")…")
                    Button("Cancel") { page.stopChanges() }.controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: page.filesTask) { await page.loadFiles(model) }
    }
}

/// The changed files of one part of the pull request, and the diff of the selected one.
private struct PullRequestFilesView: View {
    @Bindable var page: PullRequestPageModel
    @Bindable var model: RepoModel
    let range: PullRequestRange

    var body: some View {
        if let failure = page.filesFailure[range] {
            ContentUnavailableView {
                Label("Couldn’t Compare the Commits", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure).textSelection(.enabled)
            } actions: {
                Button("Retry") { page.retryFiles(range) }
            }
            .zoomedEmptyState()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let files = page.files[range] {
            if files.files.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "equal")
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ChangedFilesPane(
                    model: model, files: files.files, selection: $page.selectedFile, filter: $page.filesFilter,
                    resetID: "\(files.start) \(files.end)", isVerticalSplit: true,
                    onMark: range.hasViewed ? { page.toggleViewed($0.path, in: files, model) } : nil
                ) { file in
                    if range.hasViewed {
                        let count = page.commentCount(file.path, model)
                        if count > 0 {
                            Label("\(count)", systemImage: "text.bubble")
                                .font(.scaled(.caption).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .help("\(count) \(count == 1 ? "comment" : "comments")")
                                .accessibilityLabel("\(count) \(count == 1 ? "comment" : "comments")")
                        }
                        viewedToggle(file, files)
                    }
                } menu: { file in
                    menu(file, files)
                } detail: { navigation in
                    diff(files, navigation)
                }
                .task(id: page.placeTask(files, model)) {
                    if range.hasViewed { await page.placeComments(page.placeTask(files, model), model) }
                }
            }
        } else {
            LoadingPlaceholder("Comparing…")
        }
    }

    private func viewedToggle(_ file: FileChange, _ files: PullRequestFiles) -> some View {
        let state = page.viewed(file.path, in: files, model)
        return HStack(spacing: Space.xs) {
            if state == .changedSince {
                Text("Changed")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                    .help("Changed since viewed")
                    .accessibilityLabel("Changed since viewed")
                    .fixedSize()
            }
            Toggle("Viewed", isOn: Binding(get: { state == .yes }, set: { _ in page.toggleViewed(file.path, in: files, model) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .controlSize(.small)
                .help(state == .yes ? "Viewed (V)" : "Mark as viewed (V)")
                .accessibilityLabel("Viewed, \(file.path)")
        }
    }

    @ViewBuilder
    private func menu(_ file: FileChange, _ files: PullRequestFiles) -> some View {
        if range.hasViewed {
            Button(page.viewed(file.path, in: files, model) == .yes ? "Mark as Not Viewed" : "Mark as Viewed") {
                page.toggleViewed(file.path, in: files, model)
            }
            .keyboardShortcut(.markViewed)
            Divider()
        }
        if file.status != "D", let url = model.url {
            Button("Quick Look") { QuickLookController.shared.previewRevisionFile(revision: files.end, path: file.path, in: url) }
        }
        if model.fileExistsOnDisk(file.path) {
            Button("Open File") { model.openFile(file.path) }.keyboardShortcut(.openFile)
            Button("Show in Finder") { model.revealFile(file.path) }
        }
        if file.status != "D" {
            Button("Blame") { model.activeSheet = .blame(path: file.path, revision: files.end) }
        }
        Divider()
        Button("Save as Patch…") {
            model.saveRevisionDiffAsPatch(
                paths: file.originalPath.isEmpty ? [file.path] : [file.originalPath, file.path], start: files.start, end: files.end
            )
        }
        Divider()
        Button("Copy Relative Path") { model.copyToPasteboard(file.path) }.keyboardShortcut(.copySelected)
    }

    @ViewBuilder
    private func diff(_ files: PullRequestFiles, _ navigation: DiffFileNavigation) -> some View {
        let file = files.files.first { $0.id == page.selectedFile }
        if let file, files.generated.contains(file.path), !page.shownGenerated.contains(file.path) {
            ContentUnavailableView {
                Label("Generated File", systemImage: "gearshape")
            } description: {
                Text(file.path)
            } actions: {
                Button("Show Diff") { page.shownGenerated.insert(file.path) }
            }
            .zoomedEmptyState()
        } else {
            DiffView(
                target: file.map { .revisions(base: files.start, target: files.end, file: $0) }, repoURL: model.url,
                sideBySide: $model.diffSideBySide, findModel: model, fileNavigation: navigation,
                comments: file.flatMap { page.lineComments($0, in: files, range: range, model) }
            )
        }
    }
}

/// The commits, the newest first, above the message and the files of the selected one.
private struct PullRequestCommitsView: View {
    @Bindable var page: PullRequestPageModel
    let model: RepoModel
    let changes: PullRequestChanges
    @State private var message: (sha: String, body: String)?

    var body: some View {
        if changes.commits.isEmpty {
            ContentUnavailableView("No Commits", systemImage: "smallcircle.filled.circle")
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VSplitView {
                List(changes.commits, selection: $page.selectedCommit) { commit in Group {
                    row(commit)
                        .tag(commit.id)
                        .contextMenu {
                            Button("Open Commit") { Task { await model.openCommit(commit.id, on: page.context) } }
                            Divider()
                            Button("Copy SHA") { model.copyToPasteboard(commit.id) }.keyboardShortcut(.copySelected)
                            Button("Copy Subject") { model.copyToPasteboard(commit.subject) }
                        }
                }.zoomedListRows() }
                .copiesText { page.selectedCommit }
                .frame(
                    minHeight: Layout.commitFilesMinHeight, idealHeight: Layout.commitFilesIdealHeight, maxHeight: Layout.commitFilesMaxHeight
                )

                if let commit = changes.commits.first(where: { $0.id == page.selectedCommit }) {
                    VStack(spacing: 0) {
                        header(commit)
                        PullRequestFilesView(page: page, model: model, range: .commit(commit.id))
                    }
                    .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
                    .task(id: commit.id) {
                        guard let url = model.url, let details = try? await CommitDetailCommand.load(sha: commit.id, in: url) else { return }
                        if !Task.isCancelled { message = (commit.id, details.body) }
                    }
                } else {
                    ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                        .zoomedEmptyState()
                        .frame(maxWidth: .infinity, minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
                }
            }
        }
    }

    private func row(_ commit: Commit) -> some View {
        HStack(spacing: Space.sm) {
            AuthorAvatarView(name: commit.author, email: commit.email)
            Text(commit.subject).lineLimit(1).help(commit.subject)
            Spacer(minLength: Space.md)
            if let signature = page.signatures[commit.id], signature.isSigned {
                Image(systemName: signature == .good ? "checkmark.seal.fill" : "seal")
                    .foregroundStyle(.secondary)
                    .help(signature.summary)
                    .accessibilityLabel(signature.summary)
            }
            Group {
                Text(commit.author)
                    .lineLimit(1)
                    .frame(width: Layout.authorColumnIdeal, alignment: .leading)
                Text(commit.shortSHA)
                    .font(.scaled(.callout).monospaced())
                    .frame(width: Layout.shaColumnWidth, alignment: .leading)
                Text(commit.date, format: .dateTime.year().month().day().hour().minute())
                    .font(.scaled(.callout).monospacedDigit())
                    .lineLimit(1)
                    .frame(width: Layout.dateColumnIdeal, alignment: .trailing)
            }
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .selectsOnPress { page.selectedCommit = commit.id }
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }

    private func header(_ commit: Commit) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(commit.subject)
                .font(.scaled(.headline))
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            if let message, message.sha == commit.id, !message.body.isEmpty {
                ScrollView {
                    Text(message.body)
                        .font(.scaled(.callout))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Layout.commitEditorMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }
}
