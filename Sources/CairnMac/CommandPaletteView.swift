import AppKit
import GitCore
import SwiftUI

/// One row of the ⌘K palette.
struct PaletteItem: Identifiable {
    let id: String
    let section: String
    let title: String
    var subtitle: String = ""
    let icon: String
    let action: @MainActor () -> Void
}

/// ⌘K palette: jump to a tab or recent repository, run an action, check out a branch, or open a file
/// (C# `RepositoryCommandPalette`, `CheckoutCommandPalette`, `OpenFileCommandPalette`, `LauncherPagesCommandPalette`).
struct CommandPaletteView: View {
    var launcher: LauncherModel
    @State private var filter = ""
    @State private var selection: String?
    @State private var files: [String] = []
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private static let fileLimit = 50

    var body: some View {
        let items = visibleItems
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search actions, branches, files, repositories", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.scaled(.title3))
                    .focused($focused)
                    .onSubmit { run(items.first { $0.id == selection } ?? items.first) }
                    .onKeyPress(.downArrow) { move(1, in: items); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: items); return .handled }
            }
            .padding(Space.lg)
            Divider()
            if items.isEmpty {
                Text("No Results")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Layout.paletteListHeight)
            } else {
                list(items)
            }
        }
        .frame(width: Layout.wideSheetWidth)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
        .onChange(of: filter) { selection = visibleItems.first?.id }
        .task { await loadFiles() }
        .gridArea("command-palette", inset: 0)
    }

    private func list(_ items: [PaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || items[index - 1].section != item.section {
                            Text(item.section)
                                .font(.scaled(.caption).weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.lg)
                                .padding(.top, Space.sm)
                                .padding(.bottom, Space.xs)
                        }
                        row(item, isSelected: item.id == (selection ?? items.first?.id))
                            .id(item.id)
                    }
                }
                .padding(.vertical, Space.xs)
            }
            .frame(height: Layout.paletteListHeight)
            .onChange(of: selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ item: PaletteItem, isSelected: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: item.icon)
                .frame(width: Space.lg)
                .foregroundStyle(isSelected ? Palette.onAccent : .secondary)
            Text(item.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Space.sm)
            Text(item.subtitle)
                .font(.scaled(.caption))
                .foregroundStyle(isSelected ? Palette.onAccent : .secondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .foregroundStyle(isSelected ? Palette.onAccent : .primary)
        .padding(.horizontal, Space.sm)
        .frame(height: Layout.historyRowHeight)
        .background(
            isSelected ? Palette.accent : Color.clear,
            in: RoundedRectangle(cornerRadius: Radius.xs)
        )
        .padding(.horizontal, Space.sm)
        .contentShape(Rectangle())
        .onTapGesture { run(item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ delta: Int, in items: [PaletteItem]) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selection } ?? 0
        selection = items[min(max(current + delta, 0), items.count - 1)].id
    }

    private func run(_ item: PaletteItem?) {
        guard let item else { return }
        // Run after the palette is gone so a follow-up sheet can present.
        launcher.pendingPaletteAction = item.action
        dismiss()
    }

    private func loadFiles() async {
        guard let url = launcher.active.url else { return }
        files = (try? await RevisionFileNames.load(in: url)) ?? []
    }

    private var visibleItems: [PaletteItem] {
        var items: [PaletteItem] = []
        let model = launcher.active
        let launcher = launcher

        for (index, page) in launcher.pages.enumerated() where index != launcher.activeIndex {
            let name = page.url?.lastPathComponent ?? "New Tab"
            if PaletteFilter.matches(filter, name, page.url?.path ?? "") {
                items.append(PaletteItem(id: "tab:\(index)", section: "Tabs", title: name,
                                         subtitle: page.url?.path ?? "", icon: "square.on.square") {
                    launcher.select(index)
                })
            }
        }

        for workspace in launcher.workspaces where workspace.id != launcher.activeWorkspaceID {
            let subtitle = "\(workspace.repos.count) \(workspace.repos.count == 1 ? "tab" : "tabs")"
            if PaletteFilter.matches(filter, workspace.name, "workspace") {
                items.append(PaletteItem(id: "ws:\(workspace.id.uuidString)", section: "Workspaces",
                                         title: "Switch to \(workspace.name)", subtitle: subtitle,
                                         icon: "squares.leading.rectangle") {
                    launcher.switchWorkspace(to: workspace.id)
                })
            }
        }
        if PaletteFilter.matches(filter, "Configure Workspaces…", "workspace tabs") {
            items.append(PaletteItem(id: "ws:configure", section: "Workspaces",
                                     title: "Configure Workspaces…", subtitle: "workspace",
                                     icon: "slider.horizontal.3") {
                launcher.requestConfigureWorkspaces()
            })
        }

        let openPaths = Set(launcher.pages.compactMap { $0.url?.path })
        for entry in model.recentRepositories where !openPaths.contains(entry.path) && entry.exists {
            if PaletteFilter.matches(filter, entry.name, entry.path) {
                items.append(PaletteItem(id: "repo:\(entry.path)", section: "Repositories", title: entry.name,
                                         subtitle: entry.path, icon: "folder") {
                    launcher.open(entry.url)
                })
            }
        }

        guard let repoURL = model.url else { return items }

        items += actions(model).filter { PaletteFilter.matches(filter, $0.title, $0.subtitle) }

        for branch in PaletteFilter.checkoutBranches(model.branches, filter: filter) {
            items.append(PaletteItem(id: "branch:\(branch.ref)", section: "Checkout", title: branch.name,
                                     icon: branch.isRemote ? "network" : "arrow.triangle.branch") {
                model.requestCheckout(branch)
            })
        }

        if !filter.isEmpty {
            for path in files.lazy.filter({ PaletteFilter.matches(filter, $0) }).prefix(Self.fileLimit) {
                items.append(PaletteItem(id: "file:\(path)", section: "Open File", title: path, icon: "doc") {
                    NSWorkspace.shared.open(repoURL.appendingPathComponent(path))
                })
            }
        }
        return items
    }

    /// Repository actions, sorted by title like C# `RepositoryCommandPalette`. Subtitle is the C# keyword.
    private func actions(_ model: RepoModel) -> [PaletteItem] {
        var list: [PaletteItem] = [
            PaletteItem(id: "act:branch", section: "Actions", title: "New Branch…", subtitle: "create branch",
                        icon: "plus") { model.requestCreateBranchFromHead() },
            PaletteItem(id: "act:remote", section: "Actions", title: "Add Remote…", subtitle: "remote",
                        icon: "network") { model.activeSheet = .addRemote },
            PaletteItem(id: "act:search", section: "Actions", title: "Search Commits…", subtitle: "find",
                        icon: "magnifyingglass") { model.openCommitSearch() },
            PaletteItem(id: "act:cleanup", section: "Actions", title: "Cleanup (GC)…", subtitle: "gc prune",
                        icon: "sparkles") { model.requestCleanup() },
            PaletteItem(id: "act:reflog", section: "Actions", title: "Reflog…", subtitle: "reflog recover",
                        icon: "clock.arrow.circlepath") { model.requestReflog() },
            PaletteItem(id: "act:statistics", section: "Actions", title: "Statistics",
                        subtitle: "stats contributors authors activity heatmap hotspots charts",
                        icon: "chart.bar") { model.requestStatistics() },
            PaletteItem(id: "act:recover", section: "Actions", title: "Recover Lost Work…",
                        subtitle: "undo restore discarded backup snapshot copy deleted branch stash",
                        icon: "clock.arrow.circlepath") { model.requestRecoverLostWork() },
            PaletteItem(
                id: "act:graphHighlight",
                section: "Actions",
                title: model.isGraphHighlightingActive ? "Highlight All Commits in Graph" : "Highlight Current Branch in Graph",
                subtitle: "graph highlight dim branch",
                icon: "point.3.connected.trianglepath.dotted"
            ) { model.toggleGraphHighlighting() },
            PaletteItem(
                id: "act:focusBranch",
                section: "Actions",
                title: model.uiState.historyOptions.focusOnCurrentBranch
                    ? "Turn Off Focus on Current Branch" : "Focus on Current Branch",
                subtitle: "history filter upstream",
                icon: "scope"
            ) { model.setHistoryOption(\.focusOnCurrentBranch, !model.uiState.historyOptions.focusOnCurrentBranch) },
        ]
        if let head = model.commits.first {
            list.append(PaletteItem(id: "act:tag", section: "Actions", title: "New Tag…", subtitle: "create tag",
                                    icon: "tag") { model.activeSheet = .createTag(head) })
        }
        if !model.remotes.isEmpty {
            list.append(PaletteItem(id: "act:fetch", section: "Actions", title: model.savedFetch == nil ? "Fetch…" : "Fetch", subtitle: "fetch",
                                    icon: "arrow.down.circle") { model.requestFetch() })
            if model.currentBranch != nil {
                list.append(PaletteItem(id: "act:pull", section: "Actions", title: "Pull…", subtitle: "pull",
                                        icon: "arrow.down.to.line") { model.activeSheet = .pull })
            }
            list.append(PaletteItem(id: "act:push", section: "Actions", title: "Push…", subtitle: "push",
                                    icon: "arrow.up.to.line") { model.activeSheet = .push })
        }
        if !model.localChanges.isEmpty {
            list.append(PaletteItem(id: "act:stash", section: "Actions", title: "Stash Changes…", subtitle: "stash",
                                    icon: "tray.and.arrow.down") { model.activeSheet = .stash(nil) })
            list.append(PaletteItem(id: "act:discard", section: "Actions", title: "Discard All Changes…",
                                    subtitle: "discard", icon: "arrow.uturn.backward") {
                model.activeSheet = .discard(model.localChanges)
            })
        }
        return list.sorted { $0.title < $1.title }
    }
}
