import AppKit
import GitCore
import SwiftUI

enum CommitDetailTab: String, CaseIterable, Identifiable {
    case info
    case changes
    case files

    var id: String { rawValue }

    var title: String {
        switch self {
        case .info: "Info"
        case .changes: "Changes"
        case .files: "Files"
        }
    }

    /// Shortcut key, pressed with ⌥⌘.
    var key: KeyEquivalent {
        switch self {
        case .info: "1"
        case .changes: "2"
        case .files: "3"
        }
    }
}

struct CommitDetailView: View {
    @Bindable var model: RepoModel
    @Binding var isVerticalSplit: Bool
    @State private var showSignaturePopover = false
    @AppStorage("commitChangesViewMode") private var changesViewMode: FileChangeViewMode = .tree
    @State private var collapsedFolders: Set<String> = []

    private var selectedCommitItem: Commit? {
        guard let sha = model.selectedCommit,
              let idx = model.commitIndexByID[sha],
              idx < model.commits.count else { return nil }
        return model.commits[idx]
    }

    var body: some View {
        if let batch = model.selectedBatch {
            CommitBatchView(model: model, batch: batch)
        } else if model.selectedCommit == nil {
            ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                header
                switch model.commitDetailTab {
                case .info:
                    infoTab
                case .changes:
                    changesTab
                case .files:
                    if let sha = model.selectedCommit {
                        RevisionFilesView(model: model, revision: sha, isVerticalSplit: isVerticalSplit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var header: some View {
        HStack(spacing: Space.md) {
            Picker("Commit detail", selection: $model.commitDetailTab) {
                ForEach(CommitDetailTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Switch between Info (⌥⌘1), Changes (⌥⌘2), and Files (⌥⌘3)")

            // The Info tab already shows all of this in full.
            if model.commitDetailTab != .info, let commit = selectedCommitItem {
                // Drops the summary first, then the file count, so a narrow pane never overflows.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.md) {
                        commitSummary(commit)
                            .frame(
                                minWidth: Layout.commitSummaryMinWidth,
                                idealWidth: Layout.commitSummaryMinWidth,
                                maxWidth: .infinity,
                                alignment: .leading
                            )
                        changeTotals(showsFileCount: true)
                    }
                    changeTotals(showsFileCount: true)
                    changeTotals(showsFileCount: false)
                    Color.clear.frame(width: 0, height: 0)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
            }

            HStack(spacing: 2) {
                if let commit = selectedCommitItem {
                    commitActionsMenu(commit)
                }
                Button(
                    isVerticalSplit ? "Switch to side-by-side layout" : "Switch to top/bottom layout",
                    systemImage: isVerticalSplit ? "rectangle.split.2x1" : "rectangle.split.1x2"
                ) {
                    isVerticalSplit.toggle()
                }
                .buttonStyle(.quietIcon)
                .help(isVerticalSplit ? "Switch to side-by-side layout" : "Switch to top/bottom layout")
            }
        }
        .padding(.horizontal, Space.md)
        .frame(height: Layout.commitHeaderHeight)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func changeTotals(showsFileCount: Bool) -> some View {
        if model.commitDetailTab == .changes, !model.files.isEmpty {
            HStack(spacing: Space.sm) {
                if showsFileCount {
                    Text(fileCountText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let stat = model.selectedCommitStat {
                    DiffStatLabel(added: stat.added, deleted: stat.deleted)
                }
            }
            .fixedSize()
        }
    }

    private var fileCountText: String {
        "\(model.files.count.formatted()) \(model.files.count == 1 ? "file" : "files")"
    }

    private func commitSummary(_ commit: Commit) -> some View {
        HStack(spacing: Space.sm) {
            AuthorAvatarView(name: commit.author, email: commit.email, size: Layout.avatarSize)
                .help(commit.author)
            Text(commit.shortSHA)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(commit.subject)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(commit.subject)
        }
    }

    private func commitActionsMenu(_ commit: Commit) -> some View {
        QuietOverflowMenu(title: "Commit actions") {
            Button("Copy SHA") { model.copyToPasteboard(commit.id) }
            Button("Copy Commit Message") { Task { await model.copyCommitFullMessage(commit) } }
            Divider()
            Button("Create Branch…") { model.activeSheet = .createBranch(.commit(commit)) }
            Button("Create Tag…") { model.activeSheet = .createTag(commit) }
            Divider()
            Button("Cherry-Pick…") { model.activeSheet = .cherryPick([commit]) }
            Button("Revert…") { model.activeSheet = .revert(commit) }
        }
    }

    @ViewBuilder
    private var infoTab: some View {
        if let details = model.selectedCommitDetails {
            ScrollView(.vertical) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Space.section) {
                        VStack(alignment: .leading, spacing: Space.lg) {
                            headingSection(details)
                            bodySection(details)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .gridProbe("commitMessage", area: "commitDetail", edge: nil)

                        metadataGrid(details)
                            .frame(width: Layout.commitInfoMetadataWidth, alignment: .leading)
                            .gridProbe("commitMetadata", area: "commitMetadataColumn")
                            // Its own area: the column hangs off the trailing edge, so its x follows the window width.
                            .gridArea("commitMetadataColumn", inset: 0)
                    }
                    .frame(
                        minWidth: Layout.commitInfoTwoColumnWidth,
                        idealWidth: Layout.commitInfoTwoColumnWidth,
                        maxWidth: .infinity,
                        alignment: .leading
                    )

                    VStack(alignment: .leading, spacing: Space.lg) {
                        headingSection(details)
                            .gridProbe("commitHeading", area: "commitDetail")
                        // Dividers are overlays so their 1 pt does not push the sections off the grid.
                        metadataGrid(details)
                            .gridProbe("commitMetadataNarrow", area: "commitDetail")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Space.lg)
                            .overlay(alignment: .top) { Divider() }
                        if !details.body.isEmpty {
                            bodySection(details)
                                .gridProbe("commitBody", area: "commitDetail")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, Space.lg)
                                .overlay(alignment: .top) { Divider() }
                        }
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .gridArea("commitDetail", inset: Space.margin)
            }
            .background(Surface.editor)
        } else {
            ProgressView("Loading Commit…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func headingSection(_ details: CommitDetails) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(attributedMessage(details.subject))
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Space.xxl) { people(details) }
                VStack(alignment: .leading, spacing: Space.md) { people(details) }
            }
        }
    }

    @ViewBuilder
    private func bodySection(_ details: CommitDetails) -> some View {
        if !details.body.isEmpty {
            Text(attributedMessage(details.body))
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func people(_ details: CommitDetails) -> some View {
        personCard(
            role: "Author",
            name: details.authorName,
            email: details.authorEmail,
            date: details.authorDate
        )
        if details.isCommitterVisible {
            personCard(
                role: "Committer",
                name: details.committerName,
                email: details.committerEmail,
                date: details.committerDate
            )
        }
    }

    private func personCard(role: String, name: String, email: String, date: Date) -> some View {
        // CI bots often use their address as their name; showing it twice says nothing.
        let shownEmail = email == name ? "" : email
        return HStack(alignment: .top, spacing: Space.md) {
            AuthorAvatarView(name: name, email: email, size: Space.section)

            VStack(alignment: .leading, spacing: 2) {
                Text(role)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.xs) {
                    Text(name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if !shownEmail.isEmpty {
                        Text("<\(shownEmail)>")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.callout)
                .help(shownEmail.isEmpty ? name : "\(name) <\(shownEmail)>")

                Text("\(date, format: .relative(presentation: .numeric)) · \(date, format: .dateTime.year().month().day().hour().minute())")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(Text(date, format: .dateTime.year().month().day().hour().minute().second().timeZone()))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func metadataLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private func metadataGrid(_ details: CommitDetails) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.lg, verticalSpacing: Space.md) {
            GridRow {
                metadataLabel("SHA")
                    .gridColumnAlignment(.trailing)

                HStack(spacing: Space.xs) {
                    Text(details.sha)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(details.sha)
                    CopyButton(title: "Copy SHA", text: details.sha)
                }
            }

            if !details.refs.isEmpty {
                let isHead = selectedCommitItem?.isCurrentHead ?? false
                let badges = model.refClassifier.badges(for: details.refs, isCommitHead: isHead, compact: false)
                GridRow {
                    metadataLabel("Refs")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.xs) {
                            ForEach(badges) { RefBadgeView(badge: $0) }
                        }
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(badges) { RefBadgeView(badge: $0) }
                        }
                    }
                }
            }

            if let signature = model.selectedCommitSignature {
                GridRow {
                    metadataLabel("Signature")
                    signatureBadge(signature)
                }
            }

            if !details.parents.isEmpty {
                GridRow {
                    metadataLabel(details.parents.count == 1 ? "Parent" : "Parents")
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(details.parents, id: \.self) { parentLink($0) }
                    }
                }
            }

            GridRow {
                metadataLabel("Contained in")
                Button("Show Branches and Tags") { model.showsContainingRefs = true }
                    .controlSize(.small)
                    .help("Look up the branches and tags that contain this commit")
                    .popover(isPresented: $model.showsContainingRefs, arrowEdge: .bottom) {
                        ContainingRefsView(model: model, sha: details.sha)
                    }
            }

            if !model.files.isEmpty {
                GridRow {
                    metadataLabel("Changes")
                    changesSummary
                }
            }
        }
    }

    private func parentLink(_ sha: String) -> some View {
        let short = String(sha.prefix(10))
        let subject = model.parentSubject(sha)
        return Button {
            model.selectCommit(sha: sha)
        } label: {
            HStack(spacing: Space.sm) {
                Text(short)
                    .font(.caption.monospaced())
                    .foregroundStyle(Palette.accentText)
                    .fixedSize()
                if let subject {
                    Text(subject)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(subject.map { "Go to parent commit \(short): \($0)" } ?? "Go to parent commit \(short)")
        .accessibilityLabel("Go to parent commit \(short) \(subject ?? "")")
    }

    private var changesSummary: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text("\(fileCountText) changed")
                    .font(.callout)
                if let stat = model.selectedCommitStat {
                    DiffStatLabel(added: stat.added, deleted: stat.deleted)
                    if let fraction = stat.addedFraction {
                        HStack(spacing: 0) {
                            SemanticColor.added
                                .frame(width: Layout.diffStatBarWidth * fraction)
                            SemanticColor.deleted
                        }
                        .frame(width: Layout.diffStatBarWidth, height: Space.xs)
                        .clipShape(Capsule())
                        .accessibilityHidden(true)
                    }
                }
            }
            Button { model.commitDetailTab = .changes } label: {
                HStack(spacing: Space.xs) {
                    Text("View Changes")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
                .controlSize(.small)
                .help("Show the changed files of this commit (⌥⌘2)")
        }
    }

    private func signatureBadge(_ signature: CommitSignature) -> some View {
        let color = signatureColor(for: signature.status)
        let icon = signatureIcon(for: signature.status)
        return Button {
            showSignaturePopover.toggle()
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: icon)
                    .font(.caption)
                Text("\(signature.status.badgeLabel) (\(signature.format.displayName))")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(color)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(SemanticColor.badgeFill(for: color), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(signature.status.summary)
        .accessibilityLabel("\(signature.status.badgeLabel) \(signature.format.displayName) signature")
        .popover(isPresented: $showSignaturePopover, arrowEdge: .bottom) {
            signaturePopover(signature)
        }
    }

    private func signaturePopover(_ signature: CommitSignature) -> some View {
        let color = signatureColor(for: signature.status)
        let icon = signatureIcon(for: signature.status)
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(signature.status.badgeLabel)
                    .font(.headline)
                Text(signature.format.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 2)
                    .background(Surface.countFill, in: Capsule())
            }

            Text(signature.status.summary)
                .font(.callout)
                .foregroundStyle(.secondary)

            Divider()

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                if signature.hasSigner {
                    GridRow {
                        Text("Signer")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(signature.signer)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
                if !signature.key.isEmpty {
                    GridRow {
                        Text("Key")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        HStack(spacing: Space.xs) {
                            Text(signature.key)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            CopyButton(title: "Copy signing key fingerprint", text: signature.key)
                        }
                    }
                }
                if !signature.trustLevel.isEmpty && signature.trustLevel != "undefined" {
                    GridRow {
                        Text("Trust")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(signature.trustLevel.capitalized)
                            .font(.callout)
                    }
                }
            }
        }
        .padding(Space.lg)
        .frame(width: Layout.compactSheetWidth, alignment: .leading)
    }

    private func signatureColor(for status: CommitSignatureStatus) -> Color {
        switch status {
        case .good: SemanticColor.added
        case .unknownValidity, .expiredSignature, .expiredKey, .revokedKey: SemanticColor.warning
        case .bad, .cannotVerify: SemanticColor.error
        case .unsigned: .secondary
        }
    }

    private func signatureIcon(for status: CommitSignatureStatus) -> String {
        switch status {
        case .good: "checkmark.seal.fill"
        case .unknownValidity, .expiredSignature, .expiredKey, .revokedKey: "exclamationmark.triangle.fill"
        case .bad, .cannotVerify: "xmark.seal.fill"
        case .unsigned: "seal"
        }
    }

    private var changesTab: some View {
        let files = filteredCommitFiles
        let tree = changesViewMode == .tree ? FileChangeTree.build(from: files, id: \.id, path: \.path) : []
        let order = changesViewMode == .tree ? Self.filesInOrder(tree) : files
        return Group {
            if isVerticalSplit {
                HSplitView {
                    changesFileList(files, tree: tree)
                        .frame(
                            minWidth: Layout.commitFilesMinWidth,
                            idealWidth: Layout.commitFilesIdealWidth,
                            maxWidth: Layout.commitFilesMaxWidth,
                            maxHeight: .infinity
                        )
                    commitDiff(order)
                        .frame(minWidth: Layout.diffMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VSplitView {
                    changesFileList(files, tree: tree)
                        .frame(
                            minHeight: Layout.commitFilesMinHeight,
                            idealHeight: Layout.commitFilesIdealHeight,
                            maxHeight: Layout.commitFilesMaxHeight
                        )
                    commitDiff(order)
                        .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
                }
            }
        }
        .onChange(of: model.nextCommitFileToken) { stepFile(1, in: order) }
        .onChange(of: model.previousCommitFileToken) { stepFile(-1, in: order) }
    }

    private func commitDiff(_ order: [FileChange]) -> some View {
        let index = order.firstIndex { $0.id == model.selectedCommitFile }
        return DiffView(
            target: model.activeCommitDiffTarget,
            repoURL: model.url,
            sideBySide: $model.diffSideBySide,
            findModel: model,
            fileNavigation: DiffFileNavigation(
                canGoBack: index.map { $0 > 0 } ?? false,
                canGoForward: index.map { $0 < order.count - 1 } ?? !order.isEmpty,
                step: { stepFile($0, in: order) }
            )
        )
    }

    /// Selects the file after or before the current one, opening collapsed folders around it.
    private func stepFile(_ delta: Int, in order: [FileChange]) {
        guard !order.isEmpty else { return }
        let index = order.firstIndex { $0.id == model.selectedCommitFile }
        let next = index.map { $0 + delta } ?? (delta > 0 ? 0 : order.count - 1)
        guard order.indices.contains(next) else { return }
        let file = order[next]
        collapsedFolders = collapsedFolders.filter { !file.path.hasPrefix($0 + "/") }
        model.selectedCommitFile = file.id
    }

    private static func filesInOrder(_ tree: [FileChangeTreeNode<FileChange>]) -> [FileChange] {
        FileChangeTree.flatten(tree, collapsedFolders: []).compactMap { row in
            if case .file(let file) = row.node.kind { file } else { nil }
        }
    }

    private static func folderPaths(_ tree: [FileChangeTreeNode<FileChange>]) -> Set<String> {
        Set(FileChangeTree.flatten(tree, collapsedFolders: []).compactMap { row in
            if case .folder = row.node.kind { row.node.path } else { nil }
        })
    }

    private var filteredCommitFiles: [FileChange] {
        SearchFilters.filterFileChanges(model.files, query: model.commitFilesFilter)
    }

    private var isFilteringCommitFiles: Bool {
        !model.commitFilesFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func changesFileList(_ visibleFiles: [FileChange], tree: [FileChangeTreeNode<FileChange>]) -> some View {
        let folders = Self.folderPaths(tree)
        return VStack(spacing: 0) {
            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Filter changed files…", text: $model.commitFilesFilter)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .accessibilityLabel("Filter changed files")
                    .onExitCommand {
                        model.commitFilesFilter = ""
                    }
                if !model.commitFilesFilter.isEmpty {
                    Button {
                        model.commitFilesFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear file filter")
                    .accessibilityLabel("Clear file filter")
                }
                if !folders.isEmpty {
                    let canExpand = !collapsedFolders.isEmpty
                    Button(
                        canExpand ? "Expand All" : "Collapse All",
                        systemImage: canExpand ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
                    ) {
                        collapsedFolders = canExpand ? [] : folders
                    }
                    .buttonStyle(.quietIcon)
                    .disabled(isFilteringCommitFiles)
                    .help(canExpand ? "Expand all folders" : "Collapse all folders")
                }
                FileChangeViewModeToggle(mode: $changesViewMode)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(.bar)
            Divider()

            ScrollViewReader { proxy in
                Group {
                    if changesViewMode == .tree {
                        let rows = FileChangeTree.flatten(tree, collapsedFolders: isFilteringCommitFiles ? [] : collapsedFolders)
                        List(rows, selection: $model.selectedCommitFile) { row in
                            switch row.node.kind {
                            case .folder(let fileCount):
                                let isExpanded = !collapsedFolders.contains(row.node.path)
                                HStack(spacing: Space.xs) {
                                    Button {
                                        toggleFolder(row.node.path)
                                    } label: {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .frame(width: Space.md, height: Space.md)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(isExpanded ? "Collapse \(row.node.name)" : "Expand \(row.node.name)")

                                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                                    .foregroundStyle(.secondary)
                                    .frame(width: Space.lg)

                                    Text(row.node.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(row.node.path)

                                    Spacer()

                                    Text("\(fileCount)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.leading, CGFloat(row.depth) * Space.lg)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    toggleFolder(row.node.path)
                                }
                                .contextMenu {
                                    Button("Folder History") {
                                        model.activeSheet = .fileHistory(path: row.node.path, isDirectory: true)
                                    }
                                }

                            case .file(let f):
                                HStack(spacing: Space.xs) {
                                    Color.clear
                                    .frame(width: Space.md, height: Space.md)
                                    statusBadge(f.status)
                                    Text(row.node.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(f.path)
                                }
                                .padding(.leading, CGFloat(row.depth) * Space.lg)
                                .tag(f.id)
                                .contextMenu { fileChangeContextMenu(f) }
                            }
                        }
                        .onChange(of: model.selectedCommit) { _, _ in
                            collapsedFolders = []
                        }
                        .overlay {
                            if isFilteringCommitFiles && visibleFiles.isEmpty {
                                ContentUnavailableView.search(text: model.commitFilesFilter)
                            }
                        }
                    } else {
                        List(visibleFiles, selection: $model.selectedCommitFile) { f in
                            HStack(spacing: Space.sm) {
                                statusBadge(f.status)
                                Text(f.path).lineLimit(1).truncationMode(.middle)
                                .help(f.path)
                            }
                            .tag(f.id)
                            .contextMenu { fileChangeContextMenu(f) }
                        }
                        .overlay {
                            if isFilteringCommitFiles && visibleFiles.isEmpty {
                                ContentUnavailableView.search(text: model.commitFilesFilter)
                            }
                        }
                    }
                }
                .onChange(of: model.selectedCommitFile) { _, file in
                    if let file { proxy.scrollTo(file) }
                }
            }
        }
    }

    private func toggleFolder(_ path: String) {
        if collapsedFolders.contains(path) {
            collapsedFolders.remove(path)
        } else {
            collapsedFolders.insert(path)
        }
    }

    private func statusBadge(_ status: String) -> some View {
        Text(status)
            .font(.caption.monospaced().bold())
            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
            .background(SemanticColor.badgeFill(for: SemanticColor.forStatus(status)),
                        in: RoundedRectangle(cornerRadius: Radius.badge))
            .foregroundStyle(SemanticColor.forStatus(status))
    }

    @ViewBuilder
    private func fileChangeContextMenu(_ f: FileChange) -> some View {
        if model.fileExistsOnDisk(f.path) {
            Button("Open File") { model.openFile(f.path) }
            Button("Show in Finder") { model.revealFile(f.path) }
            Divider()
        }
        if f.status != "D", let sha = model.selectedCommit {
            Button("Blame") { model.activeSheet = .blame(path: f.path, revision: sha) }
        }
        Button("File History") { model.activeSheet = .fileHistory(path: f.path, isDirectory: false) }
        let folder = (f.path as NSString).deletingLastPathComponent
        if !folder.isEmpty {
            Button("Folder History") { model.activeSheet = .fileHistory(path: folder, isDirectory: true) }
        }
        if f.status != "D", let sha = model.selectedCommit {
            Divider()
            Button("Checkout This Revision") {
                Task { await model.checkoutFile(f.path, at: sha) }
            }
        }
        Divider()
        Button("Copy Relative Path") { model.copyToPasteboard(f.path) }
        if let full = model.fileURL(for: f.path) {
            Button("Copy Full Path") { model.copyToPasteboard(full.path) }
        }
    }

    private func attributedMessage(_ message: String) -> AttributedString {
        var result = AttributedString(message)
        let matches = IssueTracker.findLinks(in: message, rules: model.issueTrackerRules)
        for match in matches {
            if let attrRange = Range(match.range, in: result) {
                result[attrRange].link = match.url
                result[attrRange].foregroundColor = Palette.accentText
                result[attrRange].underlineStyle = .single
            }
        }
        return result
    }
}
