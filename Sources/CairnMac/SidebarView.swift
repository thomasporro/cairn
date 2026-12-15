import AppKit
import GitCore
import SwiftUI

struct SidebarView: View {
    @Bindable var model: RepoModel
    @FocusState private var filterFocused: Bool

    private var trimmedFilter: String {
        model.sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredLocalTree: [BranchTreeNode] {
        BranchTree.filter(model.localBranchTree, query: trimmedFilter)
    }

    private var filteredRemoteTree: [BranchTreeNode] {
        BranchTree.filter(model.remoteBranchTree, query: trimmedFilter)
    }

    private var filteredTags: [Tag] {
        guard !trimmedFilter.isEmpty else { return model.tags }
        return model.tags.filter { $0.name.localizedCaseInsensitiveContains(trimmedFilter) }
    }

    private var filteredSubmodules: [Submodule] {
        SearchFilters.filterSubmodules(model.submodules, query: trimmedFilter)
    }

    private var filteredWorktrees: [Worktree] {
        SearchFilters.filterWorktrees(model.worktrees, query: trimmedFilter)
    }

    var body: some View {
        List(selection: $model.sidebarSelection) {
            Section("Workspace") {
                HStack(spacing: Space.sm) {
                    Label("Local Changes", systemImage: "square.and.pencil")
                    Spacer()
                    if !model.localChanges.isEmpty {
                        Text("\(model.localChanges.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 1)
                            .background(Surface.countFill, in: Capsule())
                    }
                }
                .tag(SidebarSelection.localChanges)

                Label("History", systemImage: "square.stack.3d.up")
                    .tag(SidebarSelection.allBranches)

                HStack(spacing: Space.sm) {
                    Label("Stashes", systemImage: "tray")
                    Spacer()
                    if !model.stashes.isEmpty {
                        Text("\(model.stashes.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, Space.sm)
                            .padding(.vertical, 1)
                            .background(Surface.countFill, in: Capsule())
                    }
                }
                .tag(SidebarSelection.stashes)
            }

            Section("Local") {
                ForEach(filteredLocalTree) { node in
                    BranchTreeNodeRow(node: node, model: model, forceExpand: !trimmedFilter.isEmpty)
                }
            }

            Section {
                ForEach(filteredRemoteTree) { node in
                    BranchTreeNodeRow(node: node, model: model, forceExpand: !trimmedFilter.isEmpty)
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text("Remote")
                    Spacer()
                    SidebarHeaderButton(systemImage: "plus", help: "Add Remote…", accessibilityLabel: "Add Remote") {
                        model.activeSheet = .addRemote
                    }
                }
            }

            if !filteredTags.isEmpty {
                Section("Tags (\(filteredTags.count))") {
                    ForEach(filteredTags) { tag in
                        HStack(spacing: Space.xs) {
                            Label(tag.name, systemImage: "tag")
                                .lineLimit(1)
                                .truncationMode(.middle)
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
                }
            }

            Section {
                ForEach(filteredSubmodules) { submodule in
                    SubmoduleRow(submodule: submodule, model: model)
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text(filteredSubmodules.isEmpty ? "Submodules" : "Submodules (\(filteredSubmodules.count))")
                    Spacer()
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

            Section {
                ForEach(filteredWorktrees) { worktree in
                    WorktreeRow(worktree: worktree, model: model)
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text(filteredWorktrees.isEmpty ? "Worktrees" : "Worktrees (\(filteredWorktrees.count))")
                    Spacer()
                    SidebarHeaderButton(
                        systemImage: "scissors",
                        help: "Prune worktrees whose folders are gone",
                        accessibilityLabel: "Prune Worktrees"
                    ) {
                        Task { await model.runWorktreeCommand(Worktrees.pruneArgs) }
                    }
                    SidebarHeaderButton(systemImage: "plus", help: "Add Worktree…", accessibilityLabel: "Add Worktree") {
                        model.activeSheet = .addWorktree
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sidebarFilterBar
        }
        .navigationSplitViewColumnWidth(min: Layout.sidebarMin, ideal: Layout.sidebarIdeal)
    }

    private var sidebarFilterBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Space.xs) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Filter sidebar…", text: $model.sidebarFilter)
                    .textFieldStyle(.plain)
                    .font(.callout)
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
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear sidebar filter")
                    .accessibilityLabel("Clear sidebar filter")
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .padding(Space.sm)
        }
        .background(.bar)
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

private struct SidebarHeaderButton: View {
    let systemImage: String
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.medium))
                .imageScale(.small)
        }
        .buttonStyle(SidebarHeaderButtonStyle())
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct SidebarHeaderButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovering || configuration.isPressed ? .primary : .secondary)
            .frame(width: Space.xl, height: Space.xl)
            .background(
                configuration.isPressed
                    ? Surface.controlPressFill
                    : (isHovering ? Surface.controlHoverFill : Surface.countFill),
                in: RoundedRectangle(cornerRadius: Radius.xs)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.xs))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .onHover { isHovering = $0 }
    }
}

private struct BranchTreeNodeRow: View {
    let node: BranchTreeNode
    @Bindable var model: RepoModel
    var forceExpand: Bool = false

    private var expansionBinding: Binding<Bool> {
        if forceExpand {
            return .constant(true)
        }
        return model.expandedBinding(for: node.path)
    }

    var body: some View {
        switch node.kind {
        case .folder(let count):
            DisclosureGroup(isExpanded: expansionBinding) {
                ForEach(node.children) { child in
                    BranchTreeNodeRow(node: child, model: model, forceExpand: forceExpand)
                }
            } label: {
                HStack(spacing: Space.xs) {
                    Label(node.name, systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    let folderType: HistoryFilterType = node.path.hasPrefix("refs/remotes/") ? .remoteBranchFolder : .localBranchFolder
                    folderFilterBadge(for: node.path, type: folderType)
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contextMenu {
                    let folderType: HistoryFilterType = node.path.hasPrefix("refs/remotes/") ? .remoteBranchFolder : .localBranchFolder
                    branchFilterMenuItems(pattern: node.path, type: folderType)
                }
            }

        case .remote(let remote, let count):
            DisclosureGroup(isExpanded: expansionBinding) {
                ForEach(node.children) { child in
                    BranchTreeNodeRow(node: child, model: model, forceExpand: forceExpand)
                }
            } label: {
                HStack(spacing: Space.xs) {
                    Label(remote.name, systemImage: "network")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(remote.url)
                    Spacer()
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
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
            branchRow(branch)
        }
    }

    private func branchRow(_ b: Branch) -> some View {
        HStack(spacing: Space.xs) {
            Label(
                node.name,
                systemImage: b.isRemote ? "arrow.triangle.branch" : (b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
            )
            .fontWeight(b.isCurrent ? .semibold : .regular)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(b.name)

            Spacer()

            folderFilterBadge(for: b.ref, type: b.isLocal ? .localBranch : .remoteBranch)

            if b.isUpstreamGone {
                Text("Gone")
                    .font(.caption2)
                    .foregroundStyle(SemanticColor.warning)
                    .help("Upstream branch no longer exists on remote")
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
            Label(submodule.path, systemImage: "shippingbox")
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(submodule.isInitialized ? .primary : .secondary)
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
