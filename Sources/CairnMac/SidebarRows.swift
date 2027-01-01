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
    /// Shows the actions also without the pointer on the header.
    let keepsActions: Bool
    let onToggle: () -> Void
    @ViewBuilder let actions: () -> Actions

    @State private var isHovering = false
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        systemImage: String,
        countText: String,
        keepsActions: Bool = false,
        onToggle: @escaping () -> Void,
        @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.countText = countText
        self.keepsActions = keepsActions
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
            .opacity(isHovering || keepsActions ? 1 : 0)
            .allowsHitTesting(isHovering || keepsActions)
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
                    if let activity = model.remoteActivity, activity.remote == remote.name {
                        ProgressView()
                            .controlSize(Zoom.controlSize(.small))
                            .help(activity.title)
                            .accessibilityLabel(activity.title)
                    } else if count > 0 {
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
                    .disabled(model.isQuickFetching || model.remoteActivity != nil)
                    Button("Prune") {
                        Task { await model.pruneRemote(remote) }
                    }
                    .disabled(model.isQuickFetching || model.remoteActivity != nil)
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

            if let item = model.pullRequestsByBranch[b.ref] {
                PullRequestBadge(item: item, isOnAccent: isSelected && appearsActive)
            }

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
        .contextMenu { BranchMenu(model: model, b: b, showsKeys: true).showsMenuIcons() }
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
            .labelStyle(.titleOnly) // No item of a folder's menu has an icon.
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
        .contextMenu { TagMenu(model: model, tag: tag, showsKeys: true).showsMenuIcons() }
    }
}

/// An open pull request, or one that was closed lately. Selecting it keeps the page that is open.
struct PullRequestRow: View {
    let item: PullRequest
    let model: RepoModel

    private var isSelected: Bool { model.sidebarSelection == .pullRequest(item.number) }

    var body: some View {
        HStack(spacing: Space.xs) {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title)
                        .lineLimit(1)
                    Text("\(item.reference) · \(item.updated, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } icon: {
                icon(item.stateIcon)
            }
            .help("\(item.title)\n\(item.source.name) → \(item.target.name)")
            Spacer()
            if model.preparingCheckout == item.number {
                ProgressView().controlSize(Zoom.controlSize(.mini)).accessibilityLabel("Checking Out")
            }
            Group {
                if let checks = item.checksIcon { icon(checks) }
                if let review = item.reviewIcon { icon(review) }
            }
            .font(.scaled(.caption))
            AuthorAvatarView(name: item.author.shownName, email: item.avatarEmail)
                .background(isSelected ? Surface.editor : .clear, in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
                .help(item.author.shownName)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.openPullRequest(item) })
        .contextMenu { PullRequestMenu(item: item, model: model) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenDescription)
        .accessibilityAction(named: "Open") { model.openPullRequest(item) }
        .accessibilityAction(named: "Open in Browser") { model.openPullRequestInBrowser(item) }
    }

    private func icon(_ icon: (name: String, color: Color, help: String)) -> some View {
        PullRequestRowIcon(name: icon.name, color: icon.color).help(icon.help)
    }
}

/// A view of its own: the list tells only the views inside a row that the row has the accent color behind it.
private struct PullRequestRowIcon: View {
    let name: String
    let color: Color
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        // White on the accent color. On the gray of a list without the keyboard, `primary` would be the accent.
        Image(systemName: name).foregroundStyle(backgroundProminence == .increased ? Palette.onAccent : color)
    }
}

private struct PullRequestMenu: View {
    let item: PullRequest
    let model: RepoModel

    var body: some View {
        Button("Open") { model.openPullRequest(item) }
            .keyboardShortcut(.checkoutBranch)
        Button("Open in Browser") { model.openPullRequestInBrowser(item) }
        if let context = model.pullRequestContext {
            Divider()
            Button("Check Out") { Task { await model.checkOut(item, on: context) } }
                .disabled(model.preparingCheckout != nil)
            Button("Check Out as Worktree…") { Task { await model.checkOut(item, on: context, asWorktree: true) } }
                .disabled(model.preparingCheckout != nil)
        }
        Divider()
        Button("Copy Link") { model.copyToPasteboard(item.webURL.absoluteString) }
            .keyboardShortcut(.copySelected)
        Button("Copy Number") { model.copyToPasteboard(item.reference) }
        Button("Copy Source Branch") { model.copyToPasteboard(item.source.name) }
    }
}

/// The filter and Refresh, in the menu of the button and of the header.
struct PullRequestListMenu: View {
    let model: RepoModel

    var body: some View {
        Picker("Show", selection: Binding(get: { model.uiState.pullRequestFilter }, set: { model.setPullRequestFilter($0) })) {
            ForEach(PullRequestListFilter.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Button("Refresh") { model.requestPullRequestRefresh() }
            .disabled(!model.asksForPullRequests)
    }
}

struct PullRequestListControls: View {
    let model: RepoModel

    var body: some View {
        let filter = model.uiState.pullRequestFilter
        if model.isLoadingPullRequests {
            ProgressView()
                .controlSize(Zoom.controlSize(.small))
                .accessibilityLabel("Loading Pull Requests")
        }
        Menu {
            PullRequestListMenu(model: model)
        } label: {
            Image(systemName: filter == .open ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter == .open ? .secondary : Palette.accentText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Showing: \(filter.title)")
        .accessibilityLabel("Filter Pull Requests")
        .accessibilityValue(filter.title)
    }
}

/// Above the list: why it is missing, old or empty, with the button that helps.
struct PullRequestNoticeRow: View {
    let model: RepoModel
    @Environment(LauncherModel.self) private var launcher

    var body: some View {
        if !model.asksForPullRequests {
            row("Turn on Background Fetch in Settings to see pull requests.") {
                Button("Open Settings…") { launcher.requestSettings(.git) }
            }
        } else if let notice = model.pullRequestNotice {
            row(notice.text) { PullRequestNoticeButton(notice: notice, model: model) }
        } else if model.shownPullRequests.isEmpty, model.pullRequests.isLoaded(for: model.uiState.pullRequestFilter) {
            row(model.uiState.pullRequestFilter == .open ? "No Open Pull Requests" : "No Matching Pull Requests") {}
        }
    }

    private func row(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(text)
                .font(.scaled(.callout))
                .foregroundStyle(.secondary)
                // A sidebar list cuts its rows to one line.
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            button()
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the user can do about a notice.
struct PullRequestNoticeButton: View {
    let notice: PullRequestNotice
    let model: RepoModel
    @Environment(LauncherModel.self) private var launcher

    var body: some View {
        switch notice {
        case .connect(let account):
            Button("Connect Account…") { launcher.editAccount(AccountEditor(existing: nil, draft: account)) }
        case .signIn(let error):
            if let fix = AccountFix(error) {
                Button(fix.title) { launcher.editAccount(fix.editor) }
            } else {
                Button(error.reason == .severalAccounts ? "Choose Account…" : "Try Again") { Task { await model.signInForPullRequests() } }
            }
        case .message: EmptyView()
        }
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
