import AppKit
import GitCore
import SwiftUI

enum SidebarMotion {
    static let hover = Animation.easeOut(duration: 0.14)
    static let toggle = Animation.snappy(duration: 0.2)
    static let disclosure = Animation.default
    /// A setting found by search losing its highlight.
    static let highlightFade = Animation.easeOut(duration: 0.6)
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

        List(selection: $model.sidebarSelection) { Group {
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
                            filterMenuItems(pattern: tag.name, type: .tag)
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
        }.zoomedListRows(sidebar: true) }
        // On the list itself, before the filter field is added: keys typed there must not reach these.
        .onShortcut(.checkoutBranch) {
            guard let branch = model.selectedSidebarBranch, !branch.isCurrent else { return false }
            model.requestCheckout(branch)
            return true
        }
        .onShortcut(.renameBranch) {
            guard let branch = model.selectedSidebarBranch, branch.isLocal else { return false }
            model.activeSheet = .renameBranch(branch)
            return true
        }
        .onShortcut(.deleteBranch) {
            guard let branch = model.selectedSidebarBranch, !branch.isCurrent else { return false }
            model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [branch], allowMultiSelect: false))
            return true
        }
        .copiesText { model.selectedSidebarBranch?.name }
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

                WorkspaceSidebarRow(
                    title: "Statistics",
                    systemImage: "chart.bar",
                    count: 0,
                    isSelected: model.sidebarSelection == .statistics
                ) {
                    model.sidebarSelection = .statistics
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
                            .font(.scaled(.callout))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 0) {
                            Text("\(matched)")
                                .contentTransition(.numericText())
                            Text("/\(total)")
                        }
                        .font(.scaled(.callout).weight(.semibold).monospacedDigit())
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
        SidebarSearchField(
            prompt: "Filter branches, tags…", text: $model.sidebarFilter, focus: $filterFocused, shortcut: "⌘⌥F",
            help: "Filter branches, tags, submodules, and worktrees", label: "Sidebar filter"
        )
        .onChange(of: model.focusSidebarFilterToken) { filterFocused = true }
    }

    @ViewBuilder
    private func filterBadge(for pattern: String, type: HistoryFilterType) -> some View {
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
