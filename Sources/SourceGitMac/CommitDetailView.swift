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
    @State private var showSignaturePopover = false

    var body: some View {
        if model.selectedCommit == nil {
            ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
        } else {
            VStack(spacing: 0) {
                tabHeader
                switch model.commitDetailTab {
                case .info:
                    infoTab
                case .changes:
                    changesTab
                case .files:
                    if let sha = model.selectedCommit {
                        RevisionFilesView(model: model, revision: sha)
                    }
                }
            }
        }
    }

    private var tabHeader: some View {
        HStack(spacing: Space.sm) {
            Picker("Commit Detail", selection: $model.commitDetailTab) {
                ForEach(CommitDetailTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: Layout.commitDetailTabsWidth)

            Spacer()

            if !model.files.isEmpty, model.commitDetailTab != .files {
                Text("\(model.files.count) \(model.files.count == 1 ? "file" : "files")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(.bar)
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
            Text(initials(for: name))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: Space.section, height: Space.section)
                .background(Surface.refFill, in: Circle())
                .accessibilityHidden(true)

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
                GridRow {
                    Text("Refs")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: Space.xs) {
                        ForEach(details.refs, id: \.self) { ref in
                            Text(ref)
                                .font(.caption)
                                .foregroundStyle(Palette.accentText)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, 2)
                                .background(Surface.refFill, in: Capsule())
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

    private var changesTab: some View {
        VSplitView {
            List(model.files, selection: $model.selectedCommitFile) { f in
                HStack(spacing: Space.sm) {
                    Text(f.status)
                        .font(.caption.monospaced().bold())
                        .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                        .background(SemanticColor.badgeFill(for: SemanticColor.forStatus(f.status)),
                                    in: RoundedRectangle(cornerRadius: Radius.badge))
                        .foregroundStyle(SemanticColor.forStatus(f.status))
                    Text(f.path).lineLimit(1).truncationMode(.middle)
                        .help(f.path)
                }
                .tag(f.id)
                .contextMenu {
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
            }
            .frame(
                minHeight: Layout.commitFilesMinHeight,
                idealHeight: Layout.commitFilesIdealHeight,
                maxHeight: Layout.commitFilesMaxHeight
            )

            DiffView(target: model.activeCommitDiffTarget, repoURL: model.url, sideBySide: $model.diffSideBySide)
                .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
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
