import AppKit
import GitCore
import SwiftUI

struct WorkspaceSidebarRow: View {
    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeFill: Color {
        appearsActive ? Palette.accent : Surface.countFill
    }

    private var labelForeground: Color {
        if !appearsActive { return .secondary }
        return isSelected ? Palette.onAccent : .primary
    }

    private var iconForeground: Color {
        if !appearsActive { return .secondary }
        return isSelected ? Palette.onAccent : .secondary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Image(systemName: systemImage)
                    .frame(width: Space.lg)
                    .foregroundStyle(iconForeground)
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(labelForeground)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(isSelected && appearsActive ? Palette.onAccent : .primary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 1)
                        .background(
                            isSelected && appearsActive ? Palette.onAccent.opacity(0.22) : Surface.countFill,
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, Space.sm)
            .frame(minHeight: Zoom.pt(28))
            .background(
                isSelected ? activeFill : (isHovering ? Surface.tabHoverFill : .clear),
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(SidebarPressableButtonStyle())
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: isHovering)
        .animation(reduceMotion ? nil : SidebarMotion.toggle, value: isSelected)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarPressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : SidebarMotion.hover, value: configuration.isPressed)
    }
}

/// Shared title + icon for every sidebar section (Workspace, Local, Remote, Tags, Submodules, Worktrees).
/// Uses `Label` so DisclosureGroup sections get the exact same chevron-to-icon spacing as folder rows.
struct SidebarSectionTitle: View {
    let title: String
    let systemImage: String

    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Label {
            Text(title.uppercased())
                .font(.scaled(.callout).weight(.bold))
                .tracking(0.5)
                .foregroundStyle(appearsActive ? .primary : .secondary)
                .lineLimit(1)
        } icon: {
            Image(systemName: systemImage)
                .font(.scaled(.body).weight(.semibold))
                .foregroundStyle(appearsActive ? Palette.accentText : .secondary)
        }
    }
}

struct SidebarSectionHeader<Actions: View>: View {
    let title: String
    let systemImage: String
    let countText: String
    let onToggle: () -> Void
    @ViewBuilder let actions: () -> Actions

    @State private var isHovering = false
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        systemImage: String,
        countText: String,
        onToggle: @escaping () -> Void,
        @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.countText = countText
        self.onToggle = onToggle
        self.actions = actions
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            SidebarSectionTitle(title: title, systemImage: systemImage)
                .contentShape(Rectangle())
                .onTapGesture { onToggle() }
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(title)

            Spacer()

            HStack(spacing: Space.xs) {
                actions()
            }
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .animation(reduceMotion ? nil : SidebarMotion.hover, value: isHovering)

            Text(countText)
                .font(.scaled(.callout).weight(.semibold).monospacedDigit())
                .foregroundStyle(appearsActive ? Palette.accentText : .secondary)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : SidebarMotion.toggle, value: countText)
                .padding(.leading, Space.xs)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// Isolated observer of `model.expandedNodes` so toggling a folder never invalidates `SidebarView.body`.
struct SectionCollapseAllButton: View {
    let model: RepoModel
    let prefix: String
    let help: String
    let accessibilityLabel: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.hasExpandedFolders(prefix: prefix) {
            SidebarHeaderButton(
                systemImage: "rectangle.compress.vertical",
                help: help,
                accessibilityLabel: accessibilityLabel
            ) {
                if reduceMotion {
                    model.collapseAllFolders(prefix: prefix)
                } else {
                    withAnimation(SidebarMotion.disclosure) {
                        model.collapseAllFolders(prefix: prefix)
                    }
                }
            }
        }
    }
}

struct SidebarHeaderButton: View {
    let systemImage: String
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.scaled(.subheadline).weight(.semibold))
                .foregroundStyle(isHovering ? .primary : .secondary)
                .frame(width: Space.xl, height: Space.xl)
                .contentShape(Rectangle())
        }
        .buttonStyle(SidebarIconButtonStyle())
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: isHovering)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct SidebarIconButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.90 : 1)
            .animation(reduceMotion ? nil : SidebarMotion.hover, value: configuration.isPressed)
    }
}

struct BranchTreeNodeRow: View {
    let node: BranchTreeNode
    @Bindable var model: RepoModel
    var forceExpand: Bool = false
    private let settings = AppSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive

    private var expansionBinding: Binding<Bool> {
        if forceExpand {
            return .constant(true)
        }
        return model.expandedBinding(for: node.path)
    }

    private func toggleExpansion() {
        guard !forceExpand else { return }
        if reduceMotion {
            expansionBinding.wrappedValue.toggle()
        } else {
            withAnimation(.default) {
                expansionBinding.wrappedValue.toggle()
            }
        }
    }

    var body: some View {
        switch node.kind {
        case .folder(let count):
            if settings.value.keepCurrentBranchVisibleInCollapsedFolders && node.containsCurrentBranch {
                let isFolderExpanded = forceExpand || expansionBinding.wrappedValue
                let visibleChildren = isFolderExpanded ? node.children : node.children.filter(\.containsCurrentBranch)
                let disclosureBinding = Binding<Bool>(
                    get: { true },
                    set: { _ in toggleExpansion() }
                )
                DisclosureGroup(isExpanded: disclosureBinding) {
                    ForEach(visibleChildren) { child in
                        BranchTreeNodeRow(node: child, model: model, forceExpand: forceExpand)
                    }
                } label: {
                    folderLabel(count: count)
                }
            } else {
                DisclosureGroup(isExpanded: expansionBinding) {
                    ForEach(node.children) { child in
                        BranchTreeNodeRow(node: child, model: model, forceExpand: forceExpand)
                    }
                } label: {
                    folderLabel(count: count)
                }
            }

        case .remote(let remote, let count):
            DisclosureGroup(isExpanded: expansionBinding) {
                ForEach(node.children) { child in
                    BranchTreeNodeRow(node: child, model: model, forceExpand: forceExpand)
                }
            } label: {
                HStack(spacing: Space.xs) {
                    Label {
                        Text(remote.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        RemoteProviderIcon(
                            provider: remote.hostingContext?.provider,
                            size: Layout.sidebarRemoteIconSize,
                            fallbackSystemImage: "network",
                            useSystemFontForFallback: true
                        )
                        .foregroundStyle(.secondary)
                    }
                    .help(remote.url)
                    Spacer()
                    if count > 0 {
                        Text("\(count)")
                            .font(.scaled(.caption2).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                // Beside the click that selects the row, not instead of it.
                .simultaneousGesture(TapGesture().onEnded { toggleExpansion() })
                .contextMenu {
                    if let visitURL = remote.visitURL {
                        Button("Open in Browser") {
                            NSWorkspace.shared.open(visitURL)
                        }
                        Divider()
                    }
                    Button("Fetch") {
                        Task { await model.fetchRemote(remote) }
                    }
                    Button("Prune") {
                        Task { await model.pruneRemote(remote) }
                    }
                    if AppSettings.shared.value.backgroundFetch != .off {
                        Toggle(
                            AppSettings.shared.value.backgroundFetch == .check ? "Check in Background" : "Fetch in Background",
                            isOn: Binding(
                                get: { !remote.skipsBackgroundFetch },
                                set: { isOn in Task { await model.setSkipsBackgroundFetch(!isOn, for: remote) } }
                            )
                        )
                    }
                    Divider()
                    Button("Edit…") {
                        model.activeSheet = .editRemote(remote)
                    }
                    Button("Add Remote…") {
                        model.activeSheet = .addRemote
                    }
                    Button("Set Push URL…") {
                        Task { await model.setPushURL(remote) }
                    }
                    Button("Copy URL") {
                        model.copyToPasteboard(remote.url)
                    }
                    .keyboardShortcut(.copySelected)
                    Divider()
                    Button("Delete…", role: .destructive) {
                        model.activeSheet = .deleteRemote(remote)
                    }
                    .keyboardShortcut(.deleteSidebarItem)
                }
                .tag(SidebarSelection.remote(remote.name))
            }

        case .branch(let branch):
            branchRow(branch, displayName: node.name)
        }
    }

    private func folderLabel(count: Int) -> some View {
        HStack(spacing: Space.xs) {
            Label {
                Text(node.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            let folderType: HistoryFilterType = node.path.hasPrefix("refs/remotes/") ? .remoteBranchFolder : .localBranchFolder
            HistoryFilterBadge(model: model, pattern: node.path, type: folderType)
            Text("\(count)")
                .font(.scaled(.caption2).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { toggleExpansion() }
        .contextMenu {
            let folderType: HistoryFilterType = node.path.hasPrefix("refs/remotes/") ? .remoteBranchFolder : .localBranchFolder
            branchFilterMenuItems(pattern: node.path, type: folderType)
        }
    }

    private func branchRow(_ b: Branch, displayName: String) -> some View {
        let isSelected = model.sidebarSelection == .branch(b.id)
        let iconColor: Color = {
            if isSelected && appearsActive { return Palette.onAccent }
            if b.isCurrent && appearsActive { return Palette.accentText }
            return .secondary
        }()
        return HStack(spacing: Space.xs) {
            Label {
                Text(displayName)
                    .fontWeight(b.isCurrent ? .semibold : .regular)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: b.isRemote ? "arrow.triangle.branch" : (b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch"))
                    .foregroundStyle(iconColor)
            }
            .help(b.name)

            Spacer()

            HistoryFilterBadge(model: model, pattern: b.ref, type: b.isLocal ? .localBranch : .remoteBranch)

            if b.isUpstreamGone {
                Text("Gone")
                    .font(.scaled(.caption2))
                    .foregroundStyle(SemanticColor.warning)
                    .help("Upstream branch no longer exists on remote")
            } else if b.isUnpushed && !model.remotes.isEmpty {
                Text("Not pushed")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .help("Local branch has no upstream tracking branch")
            } else if b.ahead > 0 || b.behind > 0 {
                HStack(spacing: Space.xs) {
                    if b.ahead > 0 {
                        Text("↑\(b.ahead)")
                    }
                    if b.behind > 0 {
                        Text("↓\(b.behind)")
                    }
                }
                .font(.scaled(.caption2).monospacedDigit())
                .foregroundStyle(.secondary)
                .help(trackTooltip(ahead: b.ahead, behind: b.behind))
                .accessibilityLabel(trackTooltip(ahead: b.ahead, behind: b.behind))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            model.requestCheckout(b)
        })
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            model.navigateToBranch(b)
        })
        // Built when the menu opens, not with every row: it looks through every branch.
        .contextMenu { BranchMenu(model: model, b: b) }
        .tag(SidebarSelection.branch(b.id))
    }

    private func trackTooltip(ahead: Int, behind: Int) -> String {
        var parts: [String] = []
        if ahead > 0 { parts.append("\(ahead) ahead") }
        if behind > 0 { parts.append("\(behind) behind") }
        return parts.joined(separator: ", ") + " of upstream"
    }

    private func branchFilterMenuItems(pattern: String, type: HistoryFilterType) -> some View {
        BranchFilterMenuItems(model: model, pattern: pattern, type: type)
    }
}

/// Marks a branch, tag or folder that a History filter includes or excludes.
private struct HistoryFilterBadge: View {
    let model: RepoModel
    let pattern: String
    let type: HistoryFilterType

    var body: some View {
        let mode = model.filterMode(for: pattern, type: type)
        if mode == .included {
            Image(systemName: "eye.fill")
                .font(.scaled(.caption2))
                .foregroundStyle(Palette.accentText)
                .help("Included in History")
                .accessibilityLabel("Included in History")
        } else if mode == .excluded {
            Image(systemName: "eye.slash")
                .font(.scaled(.caption2))
                .foregroundStyle(SemanticColor.warning)
                .help("Excluded from History")
                .accessibilityLabel("Excluded from History")
        }
    }
}

/// A tag in the sidebar. Selecting it shows its commit in History.
struct TagRow: View {
    let tag: Tag
    let model: RepoModel

    var body: some View {
        HStack(spacing: Space.xs) {
            Label {
                Text(tag.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "tag")
                    .foregroundStyle(.secondary)
            }
            .help(tag.message ?? tag.sha)
            Spacer()
            HistoryFilterBadge(model: model, pattern: tag.name, type: .tag)
        }
        .contentShape(Rectangle())
        // A click on the selected tag goes back to its commit; the selection does not change then.
        .simultaneousGesture(TapGesture().onEnded { model.navigateToTag(name: tag.name) })
        .contextMenu { TagMenu(model: model, tag: tag) }
    }
}

/// The context menu of a tag row, built when it opens.
private struct TagMenu: View {
    let model: RepoModel
    let tag: Tag

    var body: some View {
        Button("New Branch…") {
            model.activeSheet = .createBranch(.tag(name: tag.name, sha: tag.sha))
        }
        Button("Checkout (Detached HEAD)") {
            Task { await model.checkoutDetached(tag.sha) }
        }
        if !model.remotes.isEmpty {
            Button("Push…") {
                model.activeSheet = .pushTag(tag)
            }
        }
        if let current = model.currentBranch {
            Button("Merge into \(current.name)…") {
                model.activeSheet = .mergeTag(tag)
            }
        }
        Divider()
        Button("Compare with HEAD") {
            model.activeSheet = .compare(start: tag.sha, end: "HEAD")
        }
        Button("Export Archive…") {
            model.activeSheet = .archive(revision: tag.sha, label: tag.name)
        }
        BranchFilterMenuItems(model: model, pattern: tag.name, type: .tag)
        let tagActions = model.customActions(for: .tag)
        if !tagActions.isEmpty {
            Menu("Custom Actions") {
                ForEach(tagActions) { action in
                    Button(action.name) {
                        model.runCustomAction(action, context: model.customActionContext(tag: tag))
                    }
                }
            }
        }
        Divider()
        Menu("Copy") {
            Button("Copy Name") { model.copyToPasteboard(tag.name) }
                .keyboardShortcut(.copySelected)
            Button("Copy SHA") { model.copyToPasteboard(tag.sha) }
            if let message = tag.message, !message.isEmpty {
                Button("Copy Message") { model.copyToPasteboard(message) }
            }
        }
        Divider()
        Button("Delete…", role: .destructive) {
            model.activeSheet = .deleteTag(tag)
        }
        .keyboardShortcut(.deleteSidebarItem)
    }
}

/// Include, exclude or clear a History filter for a branch, tag or folder.
private struct BranchFilterMenuItems: View {
    let model: RepoModel
    let pattern: String
    let type: HistoryFilterType

    var body: some View {
        let current = model.filterMode(for: pattern, type: type)
        if current != .included {
            Button("Include in History") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .included)
            }
        }
        if current != .excluded {
            Button("Exclude from History") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .excluded)
            }
        }
        if current != .none {
            Button("Clear Filter") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .none)
            }
        }
    }
}

/// The context menu of a branch row.
private struct BranchMenu: View {
    let model: RepoModel
    let b: Branch

    var body: some View {
        if b.isLocal {
            if b.isCurrent {
                if !model.remotes.isEmpty {
                    Button("Pull…") { model.activeSheet = .pull }
                    Button("Push…") { model.activeSheet = .push }
                    Divider()
                }
            } else {
                Button(model.localChanges.isEmpty ? "Checkout" : "Checkout…") {
                    model.requestCheckout(b)
                }
                if !model.isCheckedOutAnywhere(b) {
                    Button("Checkout as Worktree…") {
                        model.activeSheet = .addWorktreeFor(b)
                    }
                }
                if let current = model.currentBranch {
                    Button("Merge into \(current.name)…") {
                        model.activeSheet = .merge(b)
                    }
                    Button("Rebase \(current.name) onto \(b.name)…") {
                        model.activeSheet = .rebase(.branch(b))
                    }
                }
            }
            if !b.isCurrent, let upstream = model.upstreamBranch(of: b), !model.isCheckedOutAnywhere(b) {
                Divider()
                Button("Fast-Forward to \(upstream.name)") {
                    Task { await model.fastForward(b) }
                }
                .disabled(!(b.ahead == 0 && b.behind > 0))
                Button("Fetch \(upstream.name) into \(b.name)") {
                    Task { await model.fetchInto(b) }
                }
                .disabled(b.ahead != 0)
            }
            if !b.isCurrent, !model.remotes.isEmpty {
                Button("Push…") {
                    model.activeSheet = .pushBranch(b)
                }
            }
            if !b.isCurrent { Divider() }
            Button("New Branch…") {
                model.activeSheet = .createBranch(.branch(b))
            }
            if let flowType = model.gitFlow.branchType(for: b.name) {
                Button("Finish \(flowType.title)…") {
                    model.activeSheet = .gitFlowFinish(b, flowType)
                }
            }
            Button("Rename…") {
                model.activeSheet = .renameBranch(b)
            }
            .keyboardShortcut(.renameBranch)
            if !model.remotes.isEmpty || !b.upstream.isEmpty {
                Button("Set Upstream…") {
                    model.activeSheet = .setUpstream(b)
                }
            }
            Divider()
            if !b.isCurrent {
                Button("Compare with HEAD") {
                    model.activeSheet = .compare(start: b.ref, end: "HEAD")
                }
            }
            if !b.upstream.isEmpty, !b.isUpstreamGone {
                Button("Compare with Upstream") {
                    model.activeSheet = .compare(start: b.upstream, end: b.ref)
                }
            }
            if let prURL = model.pullRequestURL(for: b) {
                Button("Create Pull Request…") {
                    NSWorkspace.shared.open(prURL)
                }
            }
            branchFilterMenuItems(pattern: b.ref, type: .localBranch)
            Divider()
            Button("Copy Name") {
                model.copyToPasteboard(b.name)
            }
            .keyboardShortcut(.copySelected)
            Button("Export Archive…") {
                model.activeSheet = .archive(revision: b.ref, label: b.name)
            }
            let branchActions = model.customActions(for: .branch)
            if !branchActions.isEmpty {
                Menu("Custom Actions") {
                    ForEach(branchActions) { action in
                        Button(action.name) {
                            model.runCustomAction(action, context: model.customActionContext(branch: b))
                        }
                    }
                }
            }
            Divider()
            if !b.isCurrent {
                Button("Delete…", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: false))
                }
                .keyboardShortcut(.deleteSidebarItem)
            }
            if model.branches.filter({ !$0.isCurrent }).count > 1 {
                Button("Delete Multiple Branches…", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: b.isCurrent ? [] : [b], allowMultiSelect: true))
                }
            }
        } else {
            Button("Checkout…") {
                model.requestCheckout(b)
            }
            if let pair = b.remoteAndBranch, !model.branches.contains(where: { $0.isLocal && $0.name == pair.branch }) {
                Button("Checkout as Worktree…") {
                    model.activeSheet = .addWorktreeFor(b)
                }
            }
            if let current = model.currentBranch {
                Button("Merge into \(current.name)…") {
                    model.activeSheet = .merge(b)
                }
                Button("Rebase \(current.name) onto \(b.name)…") {
                    model.activeSheet = .rebase(.branch(b))
                }
            }
            Button("New Branch…") {
                model.activeSheet = .createBranch(.branch(b))
            }
            if let flowType = model.gitFlow.branchType(for: b.name) {
                Button("Finish \(flowType.title)…") {
                    model.activeSheet = .gitFlowFinish(b, flowType)
                }
            }
            Divider()
            Button("Compare with HEAD") {
                model.activeSheet = .compare(start: b.ref, end: "HEAD")
            }
            if let prURL = model.pullRequestURL(for: b) {
                Button("Create Pull Request…") {
                    NSWorkspace.shared.open(prURL)
                }
            }
            branchFilterMenuItems(pattern: b.ref, type: .remoteBranch)
            Divider()
            Button("Copy Name") {
                model.copyToPasteboard(b.name)
            }
            .keyboardShortcut(.copySelected)
            Button("Export Archive…") {
                model.activeSheet = .archive(revision: b.ref, label: b.name)
            }
            let branchActions = model.customActions(for: .branch)
            if !branchActions.isEmpty {
                Menu("Custom Actions") {
                    ForEach(branchActions) { action in
                        Button(action.name) {
                            model.runCustomAction(action, context: model.customActionContext(branch: b))
                        }
                    }
                }
            }
            Divider()
            Button("Delete…", role: .destructive) {
                model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: false))
            }
            .keyboardShortcut(.deleteSidebarItem)
            if model.branches.filter({ !$0.isCurrent }).count > 1 {
                Button("Delete Multiple Branches…", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: true))
                }
            }
        }
    }

    private func branchFilterMenuItems(pattern: String, type: HistoryFilterType) -> some View {
        BranchFilterMenuItems(model: model, pattern: pattern, type: type)
    }
}

/// One submodule: path, status, double-click to open as a repository tab.
struct SubmoduleRow: View {
    let submodule: Submodule
    let model: RepoModel

    private var statusText: String? {
        switch submodule.status {
        case .normal: nil
        case .notInitialized: "Not initialized"
        case .revisionChanged: "Revision changed"
        case .unmerged: "Unmerged"
        case .modified: "Modified"
        }
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            Label {
                Text(submodule.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(submodule.isInitialized ? .primary : .secondary)
            } icon: {
                Image(systemName: "shippingbox")
                    .foregroundStyle(.secondary)
            }
            .help([submodule.url, submodule.sha].filter { !$0.isEmpty }.joined(separator: "\n"))
            Spacer()
            if let statusText {
                Circle()
                    .fill(submodule.status == .notInitialized ? SemanticColor.warning : Palette.accent)
                    .frame(width: Space.sm, height: Space.sm)
                    .help(statusText)
                    .accessibilityLabel(statusText)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.openSubmodule(submodule) })
        .contextMenu {
            Button("Open Submodule") { model.openSubmodule(submodule) }
                .disabled(!submodule.isInitialized)
            Button(submodule.isInitialized ? "Update" : "Initialize") {
                Task { await model.updateSubmodules([submodule.path]) }
            }
            Button("Update from Remote Branch") {
                Task { await model.updateSubmodules([submodule.path], remote: true) }
            }
            .disabled(!submodule.isInitialized)
            Button("History") { model.activeSheet = .fileHistory(path: submodule.path, isDirectory: false) }
            Divider()
            Button("Set URL…") { Task { await model.setSubmoduleURL(submodule) } }
            Button("Set Branch…") { Task { await model.setSubmoduleBranch(submodule) } }
            Divider()
            Button("Copy Path") { model.copyToPasteboard(submodule.path) }
            if !submodule.url.isEmpty {
                Button("Copy URL") { model.copyToPasteboard(submodule.url) }
            }
            Divider()
            Button("Deinit…", role: .destructive) { Task { await model.deinitSubmodule(submodule) } }
                .disabled(!submodule.isInitialized)
            Button("Remove…", role: .destructive) { model.activeSheet = .removeSubmodule(submodule) }
        }
        .accessibilityAction(named: "Open Submodule") { model.openSubmodule(submodule) }
    }
}

/// One linked worktree: folder name and branch; double-click opens it as a tab.
struct WorktreeRow: View {
    let worktree: Worktree
    let model: RepoModel

    var body: some View {
        HStack(spacing: Space.xs) {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    Text(worktree.name).lineLimit(1)
                    Text(worktree.isDetached ? "Detached at \(worktree.head.prefix(7))" : worktree.branchName)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } icon: {
                Image(systemName: "rectangle.split.2x1")
                    .foregroundStyle(.secondary)
            }
            .help(worktree.path)
            Spacer()
            if worktree.isLocked {
                Image(systemName: "lock.fill")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .help("Locked")
                    .accessibilityLabel("Locked")
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.openInTab?(URL(fileURLWithPath: worktree.path)) })
        .contextMenu {
            Button("Open Worktree") { model.openInTab?(URL(fileURLWithPath: worktree.path)) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: worktree.path)]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(worktree.path, forType: .string)
            }
            Divider()
            Button(worktree.isLocked ? "Unlock" : "Lock") {
                Task { await model.runWorktreeCommand(Worktrees.lockArgs(path: worktree.path, lock: !worktree.isLocked)) }
            }
            Button("Remove…", role: .destructive) { model.activeSheet = .removeWorktree(worktree) }
                .disabled(worktree.isLocked)
        }
        .accessibilityAction(named: "Open Worktree") { model.openInTab?(URL(fileURLWithPath: worktree.path)) }
    }
}
