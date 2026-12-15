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
        if model.selectedCommit == nil {
            ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                tabHeader
                if let commit = selectedCommitItem {
                    commitSummaryBar(commit)
                }
                switch model.commitDetailTab {
                case .info:
                    infoTab
                case .changes:
                    changesTab
                case .files:
                    if let sha = model.selectedCommit {
                        RevisionFilesView(model: model, revision: sha)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var tabHeader: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                ForEach(CommitDetailTab.allCases) { tab in
                    let selected = model.commitDetailTab == tab
                    Button {
                        model.commitDetailTab = tab
                    } label: {
                        Text(tab.title)
                            .font(.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, Space.xs)
                            .overlay(alignment: .bottom) {
                                if selected {
                                    Rectangle()
                                        .fill(Palette.accent)
                                        .frame(height: 2)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            Spacer()

            if !model.files.isEmpty, model.commitDetailTab != .files {
                Text("\(model.files.count) \(model.files.count == 1 ? "file" : "files")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if model.commitDetailTab == .changes {
                FileChangeViewModeToggle(mode: $changesViewMode)
            }

            Button {
                isVerticalSplit.toggle()
            } label: {
                Image(systemName: isVerticalSplit ? "rectangle.split.2x1" : "rectangle.split.1x2")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .help(isVerticalSplit ? "Switch to side-by-side layout" : "Switch to top/bottom layout")
            .accessibilityLabel(isVerticalSplit ? "Switch to side-by-side layout" : "Switch to top/bottom layout")
        }
        .padding(.horizontal, Space.md)
        .frame(height: Layout.historyHeaderHeight + Space.xs)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func commitSummaryBar(_ commit: Commit) -> some View {
        HStack(spacing: Space.sm) {
            AuthorAvatarView(name: commit.author, email: commit.email, size: Layout.avatarSize)

            Text(commit.author)
                .font(.callout.weight(.medium))
                .lineLimit(1)

            Text(commit.shortSHA)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(1)

            Text(commit.date, format: .dateTime.year().month().day().hour().minute())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(commit.subject)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(commit.subject)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .frame(height: Layout.historyHeaderHeight + Space.xs)
        .background(Surface.editor)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var infoTab: some View {
        if let details = model.selectedCommitDetails {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Space.lg) {
                    peopleSection(details)
                        .gridProbe("commitPeople", area: "commitDetail")

                    Divider()
                        .gridProbe("commitDivider", area: "commitDetail")

                    metadataGrid(details)
                        .gridProbe("commitMetadata", area: "commitDetail")

                    Divider()
                        .gridProbe("messageDivider", area: "commitDetail")

                    messageSection(details)
                        .gridProbe("commitMessage", area: "commitDetail")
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

    private func peopleSection(_ details: CommitDetails) -> some View {
        HStack(alignment: .top, spacing: Space.xl) {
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func personCard(role: String, name: String, email: String, date: Date) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            AuthorAvatarView(name: name, email: email, size: Space.section)

            VStack(alignment: .leading, spacing: 2) {
                Text(role)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.xs) {
                    Text(name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if !email.isEmpty {
                        Text("<\(email)>")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.callout)
                .help(email.isEmpty ? name : "\(name) <\(email)>")

                Text(date, format: .dateTime.year().month().day().hour().minute().second())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func metadataGrid(_ details: CommitDetails) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.lg, verticalSpacing: Space.sm) {
            GridRow {
                Text("SHA")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .gridColumnAlignment(.trailing)

                HStack(spacing: Space.sm) {
                    Text(details.sha)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(details.sha, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Copy commit SHA")
                    .accessibilityLabel("Copy commit SHA")
                }
            }

            if !details.parents.isEmpty {
                GridRow {
                    Text("Parents")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: Space.md) {
                        ForEach(details.parents, id: \.self) { parent in
                            let short = String(parent.prefix(10))
                            Button {
                                model.selectCommit(sha: parent)
                            } label: {
                                Text(short)
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(Palette.accentText)
                                    .underline()
                            }
                            .buttonStyle(.plain)
                            .help("Jump to parent commit \(short)")
                            .accessibilityLabel("Select parent commit \(short)")
                        }
                    }
                }
            }

            if !details.refs.isEmpty {
                let classifier = RefClassifier(branches: model.branches, tags: model.tags)
                let isHead = selectedCommitItem?.isCurrentHead ?? false
                GridRow {
                    Text("Refs")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: Space.xs) {
                        ForEach(details.refs, id: \.self) { ref in
                            RefBadgeView(
                                name: ref,
                                kind: classifier.kind(for: ref, isCommitHead: isHead)
                            )
                        }
                    }
                }
            }

            if let signature = model.selectedCommitSignature {
                GridRow {
                    Text("Signature")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    signatureBadge(signature)
                }
            }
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
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(signature.key, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .help("Copy signing key fingerprint")
                            .accessibilityLabel("Copy signing key fingerprint")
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

    private func messageSection(_ details: CommitDetails) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Message")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(attributedMessage(details.fullMessage))
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var changesTab: some View {
        if isVerticalSplit {
            HSplitView {
                changesFileList
                    .frame(
                        minWidth: Layout.commitFilesMinWidth,
                        idealWidth: Layout.commitFilesIdealWidth,
                        maxWidth: Layout.commitFilesMaxWidth,
                        maxHeight: .infinity
                    )

                DiffView(target: model.activeCommitDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide, findModel: model)
                    .frame(minWidth: Layout.diffMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VSplitView {
                changesFileList
                    .frame(
                        minHeight: Layout.commitFilesMinHeight,
                        idealHeight: Layout.commitFilesIdealHeight,
                        maxHeight: Layout.commitFilesMaxHeight
                    )

                DiffView(target: model.activeCommitDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide, findModel: model)
                    .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
            }
        }
    }

    private var filteredCommitFiles: [FileChange] {
        SearchFilters.filterFileChanges(model.files, query: model.commitFilesFilter)
    }

    private var isFilteringCommitFiles: Bool {
        !model.commitFilesFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var changesFileList: some View {
        VStack(spacing: 0) {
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
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(.bar)
            Divider()

            let visibleFiles = filteredCommitFiles
            if changesViewMode == .tree {
                let tree = FileChangeTree.build(from: visibleFiles, id: \.id, path: \.path)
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

    private func initials(for name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let chars = words.prefix(2).compactMap { $0.first }
        return chars.isEmpty ? "?" : String(chars).uppercased()
    }

}
