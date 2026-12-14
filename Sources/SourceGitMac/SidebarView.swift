import GitCore
import SwiftUI

struct SidebarView: View {
    @Bindable var model: RepoModel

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
                .tag(SidebarSelection.localChanges as SidebarSelection?)

                Label("History", systemImage: "square.stack.3d.up")
                    .tag(SidebarSelection.allBranches as SidebarSelection?)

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
                .tag(SidebarSelection.stashes as SidebarSelection?)
            }

            Section("Local") {
                ForEach(model.localBranchTree) { node in
                    BranchTreeNodeRow(node: node, model: model)
                }
            }

            Section {
                ForEach(model.remoteBranchTree) { node in
                    BranchTreeNodeRow(node: node, model: model)
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text("Remote")
                    Spacer()
                    Button {
                        model.activeSheet = .addRemote
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Add Remote…")
                    .accessibilityLabel("Add Remote")
                }
            }

            if !model.tags.isEmpty {
                Section("Tags (\(model.tags.count))") {
                    ForEach(model.tags) { tag in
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
                            if !model.remotes.isEmpty {
                                Button("Push…") {
                                    model.activeSheet = .pushTag(tag)
                                }
                            }
                            Divider()
                            filterMenuItems(pattern: tag.name, type: .tag)
                            Divider()
                            Button("Delete…", role: .destructive) {
                                model.activeSheet = .deleteTag(tag)
                            }
                        }
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: Layout.sidebarMin, ideal: Layout.sidebarIdeal)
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

private struct BranchTreeNodeRow: View {
    let node: BranchTreeNode
    @Bindable var model: RepoModel

    var body: some View {
        switch node.kind {
        case .folder(let count):
            DisclosureGroup(isExpanded: model.expandedBinding(for: node.path)) {
                ForEach(node.children) { child in
                    BranchTreeNodeRow(node: child, model: model)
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
            DisclosureGroup(isExpanded: model.expandedBinding(for: node.path)) {
                ForEach(node.children) { child in
                    BranchTreeNodeRow(node: child, model: model)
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
        .onTapGesture(count: 2) {
            model.requestCheckout(b)
        }
        .contextMenu {
            if b.isLocal {
                if !b.isCurrent {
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
                Button("Rename…") {
                    model.activeSheet = .renameBranch(b)
                }
                if !model.remotes.isEmpty || !b.upstream.isEmpty {
                    Button("Set Upstream…") {
                        model.activeSheet = .setUpstream(b)
                    }
                }
                Divider()
                branchFilterMenuItems(pattern: b.ref, type: .localBranch)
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
                Divider()
                branchFilterMenuItems(pattern: b.ref, type: .remoteBranch)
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
        .tag(SidebarSelection.branch(b.id) as SidebarSelection?)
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
