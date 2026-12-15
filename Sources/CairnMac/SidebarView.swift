import AppKit
import GitCore
import SwiftUI

private enum SidebarMotion {
    static let hover = Animation.easeOut(duration: 0.14)
    static let toggle = Animation.snappy(duration: 0.2)
    static let disclosure = Animation.default
}

/// Precomputed per-render filtered sidebar snapshot so each keystroke filters trees and counts once.
@MainActor
private struct SidebarFilteredData {
    let query: String
    let localTree: [BranchTreeNode]
    let remoteTree: [BranchTreeNode]
    let tags: [Tag]
    let submodules: [Submodule]
    let worktrees: [Worktree]
    let totalLocal: Int
    let totalRemote: Int
    let filteredLocal: Int
    let filteredRemote: Int

    var isFiltering: Bool { !query.isEmpty }
    var matchedTotal: Int { filteredLocal + filteredRemote + tags.count + submodules.count + worktrees.count }

    func totalAll(model: RepoModel) -> Int {
        totalLocal + totalRemote + model.tags.count + model.submodules.count + model.worktrees.count
    }

    func countText(filtered: Int, total: Int) -> String {
        isFiltering ? "\(filtered)/\(total)" : "\(total)"
    }

    static func build(from model: RepoModel) -> SidebarFilteredData {
        let query = model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        var totalLocal = 0
        var totalRemote = 0
        for branch in model.branches {
            if branch.isLocal { totalLocal += 1 } else { totalRemote += 1 }
        }
        if query.isEmpty {
            return SidebarFilteredData(
                query: query,
                localTree: model.localBranchTree,
                remoteTree: model.remoteBranchTree,
                tags: model.tags,
                submodules: model.submodules,
                worktrees: model.worktrees,
                totalLocal: totalLocal,
                totalRemote: totalRemote,
                filteredLocal: totalLocal,
                filteredRemote: totalRemote
            )
        }
        let localTree = BranchTree.filter(model.localBranchTree, query: query)
        let remoteTree = BranchTree.filter(model.remoteBranchTree, query: query)
        let tags = model.tags.filter { $0.name.localizedCaseInsensitiveContains(query) }
        let submodules = SearchFilters.filterSubmodules(model.submodules, query: query)
        let worktrees = SearchFilters.filterWorktrees(model.worktrees, query: query)
        return SidebarFilteredData(
            query: query,
            localTree: localTree,
            remoteTree: remoteTree,
            tags: tags,
            submodules: submodules,
            worktrees: worktrees,
            totalLocal: totalLocal,
            totalRemote: totalRemote,
            filteredLocal: countBranches(in: localTree),
            filteredRemote: countBranches(in: remoteTree)
        )
    }

    private static func countBranches(in nodes: [BranchTreeNode]) -> Int {
        nodes.reduce(0) { total, node in
            switch node.kind {
            case .branch: total + 1
            case .folder(let count), .remote(_, let count): total + count
            }
        }
    }
}

struct SidebarView: View {
    @Bindable var model: RepoModel
    @FocusState private var filterFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func sectionExpandedBinding(_ id: String, isFiltering: Bool) -> Binding<Bool> {
        if isFiltering {
            return .constant(true)
        }
        return model.sectionExpandedBinding(for: id)
    }

    private func toggleSection(_ id: String, isFiltering: Bool) {
        guard !isFiltering else { return }
        let binding = model.sectionExpandedBinding(for: id)
        if reduceMotion {
            binding.wrappedValue.toggle()
        } else {
            withAnimation(SidebarMotion.disclosure) {
                binding.wrappedValue.toggle()
            }
        }
    }

    var body: some View {
        let data = SidebarFilteredData.build(from: model)
        let localExpanded = sectionExpandedBinding("local", isFiltering: data.isFiltering)
        let remoteExpanded = sectionExpandedBinding("remote", isFiltering: data.isFiltering)
        let tagsExpanded = sectionExpandedBinding("tags", isFiltering: data.isFiltering)
        let submodulesExpanded = sectionExpandedBinding("submodules", isFiltering: data.isFiltering)
        let worktreesExpanded = sectionExpandedBinding("worktrees", isFiltering: data.isFiltering)

        List(selection: $model.sidebarSelection) {
            DisclosureGroup(isExpanded: localExpanded) {
                ForEach(data.localTree) { node in
                    BranchTreeNodeRow(node: node, model: model, forceExpand: data.isFiltering)
                }
            } label: {
                SidebarSectionHeader(
                    title: "Local",
                    systemImage: "laptopcomputer",
                    countText: data.countText(filtered: data.filteredLocal, total: data.totalLocal),
                    onToggle: { toggleSection("local", isFiltering: data.isFiltering) }
                ) {
                    if !data.isFiltering, localExpanded.wrappedValue {
                        SectionCollapseAllButton(
                            model: model,
                            prefix: "refs/heads/",
                            help: "Collapse all folders in Local",
                            accessibilityLabel: "Collapse All Local Folders"
                        )
                    }
                }
            }
            .id("section-local")

            DisclosureGroup(isExpanded: remoteExpanded) {
                ForEach(data.remoteTree) { node in
                    BranchTreeNodeRow(node: node, model: model, forceExpand: data.isFiltering)
                }
            } label: {
                SidebarSectionHeader(
                    title: "Remote",
                    systemImage: "cloud",
                    countText: data.countText(filtered: data.filteredRemote, total: data.totalRemote),
                    onToggle: { toggleSection("remote", isFiltering: data.isFiltering) }
                ) {
                    if !data.isFiltering, remoteExpanded.wrappedValue {
                        SectionCollapseAllButton(
                            model: model,
                            prefix: "refs/remotes/",
                            help: "Collapse all folders in Remote",
                            accessibilityLabel: "Collapse All Remote Folders"
                        )
                    }
                    SidebarHeaderButton(systemImage: "plus", help: "Add Remote…", accessibilityLabel: "Add Remote") {
                        model.activeSheet = .addRemote
                    }
                }
            }
            .id("section-remote")

            DisclosureGroup(isExpanded: tagsExpanded) {
                ForEach(data.tags) { tag in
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
                            filterBadge(for: tag.name, type: .tag)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.sidebarSelection = .allBranches
                            model.selectCommit(sha: tag.sha)
                        }
                        .contextMenu {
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
                            Divider()
                            Button("Compare with HEAD") {
                                model.activeSheet = .compare(start: tag.sha, end: "HEAD")
                            }
                            Button("Export Archive…") {
                                model.activeSheet = .archive(revision: tag.sha, label: tag.name)
                            }
                            filterMenuItems(pattern: tag.name, type: .tag)
                            Divider()
                            Menu("Copy") {
                                Button("Copy Name") { model.copyToPasteboard(tag.name) }
                                Button("Copy SHA") { model.copyToPasteboard(tag.sha) }
                                if let message = tag.message, !message.isEmpty {
                                    Button("Copy Message") { model.copyToPasteboard(message) }
                                }
                            }
                            Divider()
                            Button("Delete…", role: .destructive) {
                                model.activeSheet = .deleteTag(tag)
                            }
                        }
                    }
                } label: {
                    SidebarSectionHeader(
                        title: "Tags",
                        systemImage: "tag",
                        countText: data.countText(filtered: data.tags.count, total: model.tags.count),
                        onToggle: { toggleSection("tags", isFiltering: data.isFiltering) }
                    )
                }
                .id("section-tags")

            DisclosureGroup(isExpanded: submodulesExpanded) {
                ForEach(data.submodules) { submodule in
                    SubmoduleRow(submodule: submodule, model: model)
                }
            } label: {
                SidebarSectionHeader(
                    title: "Submodules",
                    systemImage: "shippingbox",
                    countText: data.countText(filtered: data.submodules.count, total: model.submodules.count),
                    onToggle: { toggleSection("submodules", isFiltering: data.isFiltering) }
                ) {
                    if model.submodules.contains(where: { !$0.isInitialized || $0.status == .revisionChanged }) {
                        SidebarHeaderButton(
                            systemImage: "arrow.triangle.2.circlepath",
                            help: "Update All Submodules",
                            accessibilityLabel: "Update All Submodules"
                        ) {
                            Task { await model.updateSubmodules([]) }
                        }
                    }
                    SidebarHeaderButton(systemImage: "plus", help: "Add Submodule…", accessibilityLabel: "Add Submodule") {
                        model.activeSheet = .addSubmodule
                    }
                }
            }
            .id("section-submodules")

            DisclosureGroup(isExpanded: worktreesExpanded) {
                ForEach(data.worktrees) { worktree in
                    WorktreeRow(worktree: worktree, model: model)
                }
            } label: {
                SidebarSectionHeader(
                    title: "Worktrees",
                    systemImage: "rectangle.split.2x1",
                    countText: data.countText(filtered: data.worktrees.count, total: model.worktrees.count),
                    onToggle: { toggleSection("worktrees", isFiltering: data.isFiltering) }
                ) {
                    if !model.worktrees.isEmpty {
                        SidebarHeaderButton(
                            systemImage: "scissors",
                            help: "Prune worktrees whose folders were deleted on disk",
                            accessibilityLabel: "Prune Worktrees"
                        ) {
                            Task { await model.runWorktreeCommand(Worktrees.pruneArgs) }
                        }
                    }
                    SidebarHeaderButton(systemImage: "plus", help: "Add Worktree…", accessibilityLabel: "Add Worktree") {
                        model.activeSheet = .addWorktree
                    }
                }
            }
            .id("section-worktrees")
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            sidebarTopHeader(data: data)
        }
        .onChange(of: model.sidebarSelection) { _, newSelection in
            if case .branch(let ref) = newSelection {
                model.navigateToBranch(ref: ref)
            }
        }
        .navigationSplitViewColumnWidth(min: Layout.sidebarMin, ideal: Layout.sidebarIdeal)
    }

    /// Pinned Workspace navigation + visible filter bar above the scrollable accordion list.
    private func sidebarTopHeader(data: SidebarFilteredData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.sm) {
                    SidebarSectionTitle(title: "Workspace", systemImage: "square.grid.2x2")
                    Spacer()
                }
                .padding(.horizontal, Space.sm)
                .padding(.bottom, Space.xs)

                WorkspaceSidebarRow(
                    title: "Local Changes",
                    systemImage: "square.and.pencil",
                    count: model.localChanges.count,
                    isSelected: model.sidebarSelection == .localChanges
                ) {
                    model.sidebarSelection = .localChanges
                }
                .padding(.leading, Space.sm)

                WorkspaceSidebarRow(
                    title: "History",
                    systemImage: "square.stack.3d.up",
                    count: 0,
                    isSelected: model.sidebarSelection == .allBranches
                ) {
                    model.sidebarSelection = .allBranches
                }
                .padding(.leading, Space.sm)

                WorkspaceSidebarRow(
                    title: "Stashes",
                    systemImage: "tray",
                    count: model.stashes.count,
                    isSelected: model.sidebarSelection == .stashes
                ) {
                    model.sidebarSelection = .stashes
                }
                .padding(.leading, Space.sm)
            }
            .padding(.horizontal, Space.sm)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.sm)

            sidebarFilterBar
                .zIndex(1)

            VStack(spacing: 0) {
                if data.isFiltering {
                    let matched = data.matchedTotal
                    let total = data.totalAll(model: model)
                    HStack(spacing: Space.xs) {
                        Text("Viewing")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 0) {
                            Text("\(matched)")
                                .contentTransition(.numericText())
                            Text("/\(total)")
                        }
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.accentText)
                        .animation(reduceMotion ? nil : SidebarMotion.toggle, value: matched)
                        Spacer()
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.bottom, Space.sm)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .animation(reduceMotion ? nil : SidebarMotion.toggle, value: data.isFiltering)
    }

    private var sidebarFilterBar: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.callout.weight(.medium))
                .foregroundStyle(filterFocused ? Palette.accentText : .secondary)
                .animation(reduceMotion ? nil : SidebarMotion.hover, value: filterFocused)
            TextField("Filter branches, tags…", text: $model.sidebarFilter)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($filterFocused)
                .help("Filter branches, tags, submodules, and worktrees (⌘⌥F)")
                .accessibilityLabel("Filter sidebar")
                .onChange(of: model.focusSidebarFilterToken) { _, _ in
                    filterFocused = true
                }
                .onExitCommand {
                    if !model.sidebarFilter.isEmpty {
                        model.sidebarFilter = ""
                    } else {
                        filterFocused = false
                    }
                }
            if !model.sidebarFilter.isEmpty {
                Button {
                    model.sidebarFilter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .help("Clear sidebar filter")
                .accessibilityLabel("Clear sidebar filter")
            } else if !filterFocused {
                Text("⌘⌥F")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: model.sidebarFilter.isEmpty)
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: filterFocused)
        .padding(.horizontal, Space.md)
        .frame(minHeight: 32)
        .background(Surface.countFill, in: Capsule())
        .overlay(Capsule().strokeBorder(filterFocused ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1))
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
    }

    @ViewBuilder
    private func filterBadge(for pattern: String, type: HistoryFilterType) -> some View {
        let mode = model.filterMode(for: pattern, type: type)
        if mode == .included {
            Image(systemName: "eye.fill")
                .font(.caption2)
                .foregroundStyle(Palette.accentText)
                .help("Included in History")
                .accessibilityLabel("Included in History")
        } else if mode == .excluded {
            Image(systemName: "eye.slash")
                .font(.caption2)
                .foregroundStyle(SemanticColor.warning)
                .help("Excluded from History")
                .accessibilityLabel("Excluded from History")
        }
    }

    @ViewBuilder
    private func filterMenuItems(pattern: String, type: HistoryFilterType) -> some View {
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

private struct WorkspaceSidebarRow: View {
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
                        .font(.caption.monospacedDigit())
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
            .frame(minHeight: 28)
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
private struct SidebarSectionTitle: View {
    let title: String
    let systemImage: String

    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Label {
            Text(title.uppercased())
                .font(.callout.weight(.bold))
                .tracking(0.5)
                .foregroundStyle(appearsActive ? .primary : .secondary)
                .lineLimit(1)
        } icon: {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(appearsActive ? Palette.accentText : .secondary)
        }
    }
}

private struct SidebarSectionHeader<Actions: View>: View {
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
                .font(.callout.weight(.semibold).monospacedDigit())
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
private struct SectionCollapseAllButton: View {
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

private struct SidebarHeaderButton: View {
    let systemImage: String
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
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

private struct BranchTreeNodeRow: View {
    let node: BranchTreeNode
    @Bindable var model: RepoModel
    var forceExpand: Bool = false
    private var settings = AppSettings.shared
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
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { toggleExpansion() }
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
                    Divider()
                    Button("Edit…") {
                        model.activeSheet = .editRemote(remote)
                    }
                    Button("Add Remote…") {
                        model.activeSheet = .addRemote
                    }
                    Button("Copy URL") {
                        model.copyToPasteboard(remote.url)
                    }
                    Divider()
                    Button("Delete…", role: .destructive) {
                        model.activeSheet = .deleteRemote(remote)
                    }
                }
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
            folderFilterBadge(for: node.path, type: folderType)
            Text("\(count)")
                .font(.caption2.monospacedDigit())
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

            folderFilterBadge(for: b.ref, type: b.isLocal ? .localBranch : .remoteBranch)

            if b.isUpstreamGone {
                Text("Gone")
                    .font(.caption2)
                    .foregroundStyle(SemanticColor.warning)
                    .help("Upstream branch no longer exists on remote")
            } else if b.isUnpushed && !model.remotes.isEmpty {
                Text("Not pushed")
                    .font(.caption2)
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
                .font(.caption2.monospacedDigit())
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
        .contextMenu {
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
                    if let current = model.currentBranch {
                        Button("Merge into \(current.name)…") {
                            model.activeSheet = .merge(b)
                        }
                        Button("Rebase \(current.name) onto \(b.name)…") {
                            model.activeSheet = .rebase(.branch(b))
                        }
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
                Button("Rename…") {
                    model.activeSheet = .renameBranch(b)
                }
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
                Button("Copy Branch Name") {
                    model.copyToPasteboard(b.name)
                }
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
                Button("Copy Branch Name") {
                    model.copyToPasteboard(b.name)
                }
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
                if model.branches.filter({ !$0.isCurrent }).count > 1 {
                    Button("Delete Multiple Branches…", role: .destructive) {
                        model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: true))
                    }
                }
            }
        }
        .tag(SidebarSelection.branch(b.id))
    }

    private func trackTooltip(ahead: Int, behind: Int) -> String {
        var parts: [String] = []
        if ahead > 0 { parts.append("\(ahead) ahead") }
        if behind > 0 { parts.append("\(behind) behind") }
        return parts.joined(separator: ", ") + " of upstream"
    }

    @ViewBuilder
    private func folderFilterBadge(for pattern: String, type: HistoryFilterType) -> some View {
        let mode = model.filterMode(for: pattern, type: type)
        if mode == .included {
            Image(systemName: "eye.fill")
                .font(.caption2)
                .foregroundStyle(Palette.accentText)
                .help("Included in History")
                .accessibilityLabel("Included in History")
        } else if mode == .excluded {
            Image(systemName: "eye.slash")
                .font(.caption2)
                .foregroundStyle(SemanticColor.warning)
                .help("Excluded from History")
                .accessibilityLabel("Excluded from History")
        }
    }

    @ViewBuilder
    private func branchFilterMenuItems(pattern: String, type: HistoryFilterType) -> some View {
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

/// One submodule: path, status, double-click to open as a repository tab.
private struct SubmoduleRow: View {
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
            if !submodule.url.isEmpty {
                Button("Copy URL") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(submodule.url, forType: .string)
                }
            }
            Divider()
            Button("Remove…", role: .destructive) { model.activeSheet = .removeSubmodule(submodule) }
        }
        .accessibilityAction(named: "Open Submodule") { model.openSubmodule(submodule) }
    }
}

/// One linked worktree: folder name and branch; double-click opens it as a tab.
private struct WorktreeRow: View {
    let worktree: Worktree
    let model: RepoModel

    var body: some View {
        HStack(spacing: Space.xs) {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    Text(worktree.name).lineLimit(1)
                    Text(worktree.isDetached ? "Detached at \(worktree.head.prefix(7))" : worktree.branchName)
                        .font(.caption)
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
                    .font(.caption2)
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
