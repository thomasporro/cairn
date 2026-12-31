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
    /// Set: picking the row opens this second list instead of running `action`.
    var opens: PaletteStep? = nil
    let action: @MainActor () -> Void
}

/// A palette command that asks for its target in a second list (C# `BlameCommandPalette` and friends).
enum PaletteStep {
    case blame, fileHistory, compare, merge

    var title: String {
        switch self {
        case .blame: "Blame"
        case .fileHistory: "File History"
        case .compare: "Compare with HEAD"
        case .merge: "Merge into Current Branch"
        }
    }

    var prompt: String {
        switch self {
        case .blame, .fileHistory: "Search files"
        case .compare: "Search branches and tags"
        case .merge: "Search branches"
        }
    }
}

/// ⌘K palette: jump to a tab or recent repository, run an action, check out a branch, or open a file
/// (C# `RepositoryCommandPalette`, `CheckoutCommandPalette`, `OpenFileCommandPalette`, `LauncherPagesCommandPalette`).
struct CommandPaletteView: View {
    var launcher: LauncherModel
    @State var step: PaletteStep?
    @State private var filter = ""
    @State private var selection: String?
    @State private var files: [String] = []
    /// `files` ranked for `key`, off the main actor: 40,000 paths take ~75 ms for one letter.
    @State private var fileHits: (key: FileRankKey?, paths: [String]) = (nil, [])
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private static let fileLimit = 50
    private static let openFileSection = "Open File"

    var body: some View {
        let items = visibleItems
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                if let step {
                    Text("\(step.title) ›")
                        .font(.scaled(.title3))
                        .foregroundStyle(.secondary)
                }
                TextField(step?.prompt ?? "Search actions, branches, files, repositories", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.scaled(.title3))
                    .focused($focused)
                    .onSubmit {
                        guard fileHits.key != fileRankKey else { return run(items.first { $0.id == selection } ?? items.first) }
                        // Typed faster than the ranking: rank now so Enter never opens a file from the last query.
                        fileHits = (fileRankKey, Self.rank(files, filter, limit: fileLimit))
                        let fresh = visibleItems
                        run(fresh.first { $0.id == selection } ?? fresh.first)
                    }
                    .onKeyPress(.downArrow) { move(1, in: items); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: items); return .handled }
                    .onKeyPress(.delete) {
                        guard filter.isEmpty, step != nil else { return .ignored }
                        enter(nil)
                        return .handled
                    }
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
        .onExitCommand { if step == nil { dismiss() } else { enter(nil) } }
        .onChange(of: filter) { selection = nil }  // nil selects the first row; saves another ranking pass
        .task { await loadFiles() }
        .task(id: fileRankKey) { await rankFiles() }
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
            .onChange(of: filter) {
                if let first = items.first { proxy.scrollTo(first.id) }
            }
        }
    }

    private func row(_ item: PaletteItem, isSelected: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: item.icon)
                .frame(width: Space.lg)
                .foregroundStyle(isSelected ? Palette.onAccent : .secondary)
            Text(highlighted(item.title)).lineLimit(1).truncationMode(.middle)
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

    /// `title` with the letters the search matched in bold, as in VS Code.
    private func highlighted(_ title: String) -> AttributedString {
        let matched = Set(PaletteFilter.fuzzyMatch(filter, title)?.positions ?? [])
        var text = AttributedString()
        for (index, character) in title.enumerated() {
            var part = AttributedString(String(character))
            if matched.contains(index) { part.inlinePresentationIntent = .stronglyEmphasized }
            text += part
        }
        return text
    }

    private func move(_ delta: Int, in items: [PaletteItem]) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selection } ?? 0
        selection = items[min(max(current + delta, 0), items.count - 1)].id
    }

    private func run(_ item: PaletteItem?) {
        guard let item else { return }
        if let next = item.opens { return enter(next) }
        // Run after the palette is gone so a follow-up sheet can present.
        launcher.pendingPaletteAction = item.action
        dismiss()
    }

    /// Shows `next`'s list, or the main list for nil, with an empty search.
    private func enter(_ next: PaletteStep?) {
        step = next
        filter = ""
        selection = nil
    }

    /// The second list of `step`. Picking a row opens its sheet with the chosen target.
    private func stepItems(_ step: PaletteStep, _ model: RepoModel) -> [PaletteItem] {
        switch step {
        case .blame, .fileHistory:
            return fileHits.paths.map { path in
                PaletteItem(id: "file:\(path)", section: "Files", title: path, icon: "doc") {
                    model.activeSheet = step == .blame
                        ? .blame(path: path, revision: "HEAD")
                        : .fileHistory(path: path, isDirectory: false)
                }
            }
        case .compare:
            let branches = PaletteFilter.checkoutBranches(model.branches, filter: filter).map { branch in
                PaletteItem(id: "branch:\(branch.ref)", section: "Branches", title: branch.name,
                            icon: branch.isRemote ? "network" : "arrow.triangle.branch") {
                    model.activeSheet = .compare(start: branch.ref, end: "HEAD")
                }
            }
            return branches + PaletteFilter.compareTags(model.tags, filter: filter).map { tag in
                PaletteItem(id: "tag:\(tag.name)", section: "Tags", title: tag.name, icon: "tag") {
                    model.activeSheet = .compare(start: tag.sha, end: "HEAD")
                }
            }
        case .merge:
            return PaletteFilter.checkoutBranches(model.branches, filter: filter).map { branch in
                PaletteItem(id: "branch:\(branch.ref)", section: "Branches", title: branch.name,
                            icon: branch.isRemote ? "network" : "arrow.triangle.branch") {
                    model.activeSheet = .merge(branch)
                }
            }
        }
    }

    private struct FileRankKey: Hashable {
        let query: String
        let files: Int
        let limit: Int
    }

    private var fileRankKey: FileRankKey { FileRankKey(query: filter, files: files.count, limit: fileLimit) }
    /// The main list shows files only once something is typed, and at most `fileLimit` of them.
    private var fileLimit: Int { step == nil ? Self.fileLimit : .max }

    nonisolated private static func rank(_ files: [String], _ query: String, limit: Int) -> [String] {
        if query.isEmpty && limit < .max { return [] }
        return Array(PaletteFilter.ranked(files, filter: query) { [$0] }.prefix(limit))
    }

    private func rankFiles() async {
        let (files, key) = (files, fileRankKey)
        let paths = await Task.detached(priority: .userInitiated) { Self.rank(files, key.query, limit: key.limit) }.value
        guard !Task.isCancelled else { return }
        fileHits = (key, paths)
    }

    private func loadFiles() async {
        guard let url = launcher.active.url else { return }
        files = (try? await RevisionFileNames.load(in: url)) ?? []
    }

    private var visibleItems: [PaletteItem] {
        let model = launcher.active
        if let step { return stepItems(step, model) }
        // Open File always comes last, whatever its score.
        let items = mainItems(model)
        let files = items.filter { $0.section == Self.openFileSection }
        let others = items.filter { $0.section != Self.openFileSection }
        return PaletteFilter.bestSectionFirst(others, filter: filter, section: \.section) {
            [$0.title, $0.subtitle]
        } + files
    }

    private func mainItems(_ model: RepoModel) -> [PaletteItem] {
        var items: [PaletteItem] = []
        let launcher = launcher

        /// Adds one section, best fuzzy match first.
        func add(_ section: [PaletteItem], keys: (PaletteItem) -> [String] = { [$0.title, $0.subtitle] }) {
            items += PaletteFilter.ranked(section, filter: filter, keys: keys)
        }

        add(launcher.pages.enumerated().filter { $0.offset != launcher.activeIndex }.map { index, page in
            PaletteItem(id: "tab:\(index)", section: "Tabs", title: page.url?.lastPathComponent ?? "New Tab",
                        subtitle: page.url?.path ?? "", icon: "square.on.square") {
                launcher.select(index)
            }
        })

        let workspaces = launcher.workspaces.filter { $0.id != launcher.activeWorkspaceID }.map { workspace in
            PaletteItem(id: "ws:\(workspace.id.uuidString)", section: "Workspaces",
                        title: "Switch to \(workspace.name)",
                        subtitle: "\(workspace.repos.count) \(workspace.repos.count == 1 ? "tab" : "tabs")",
                        icon: "squares.leading.rectangle") {
                launcher.switchWorkspace(to: workspace.id)
            }
        }
        let configure = PaletteItem(id: "ws:configure", section: "Workspaces", title: "Configure Workspaces…",
                                    subtitle: "workspace", icon: "slider.horizontal.3") {
            launcher.requestConfigureWorkspaces()
        }
        add(workspaces + [configure]) { [$0.title, $0.subtitle, "workspace"] }

        let openPaths = Set(launcher.pages.compactMap { $0.url?.path })
        add(model.recentRepositories.filter { !openPaths.contains($0.path) && $0.exists }.map { entry in
            PaletteItem(id: "repo:\(entry.path)", section: "Repositories", title: entry.name,
                        subtitle: entry.path, icon: "folder") {
                launcher.open(entry.url)
            }
        })

        guard let repoURL = model.url else { return items }

        add(actions(model))

        for branch in PaletteFilter.checkoutBranches(model.branches, filter: filter) {
            items.append(PaletteItem(id: "branch:\(branch.ref)", section: "Checkout", title: branch.name,
                                     icon: branch.isRemote ? "network" : "arrow.triangle.branch") {
                model.requestCheckout(branch)
            })
        }

        if !filter.isEmpty {
            for path in fileHits.paths {
                items.append(PaletteItem(id: "file:\(path)", section: Self.openFileSection, title: path, icon: "doc") {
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
            PaletteItem(id: "act:blame", section: "Actions", title: "Blame…", subtitle: "blame",
                        icon: "person.text.rectangle", opens: .blame) {},
            PaletteItem(id: "act:fileHistory", section: "Actions", title: "File History…", subtitle: "history",
                        icon: "clock", opens: .fileHistory) {},
            PaletteItem(id: "act:compare", section: "Actions", title: "Compare…", subtitle: "compare diff",
                        icon: "arrow.left.arrow.right", opens: .compare) {},
            PaletteItem(id: "act:applyPatch", section: "Actions", title: "Apply Patch…", subtitle: "apply patch",
                        icon: "bandage") { model.requestApplyPatch() },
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
        if let branch = model.currentBranch, let title = model.createPullRequestTitle(for: branch) {
            list.append(PaletteItem(id: "act:createPullRequest", section: "Actions", title: title, subtitle: "pr review github",
                                    icon: "arrow.triangle.pull") { model.createPullRequest(from: branch) })
        }
        if model.currentBranch != nil {
            list.append(PaletteItem(id: "act:merge", section: "Actions", title: "Merge…", subtitle: "merge",
                                    icon: "arrow.triangle.merge", opens: .merge) {})
        }
        if !model.localChanges.isEmpty {
            list.append(PaletteItem(id: "act:stash", section: "Actions", title: "Stash Changes…", subtitle: "stash",
                                    icon: "tray.and.arrow.down") { model.activeSheet = .stash(nil) })
            list.append(PaletteItem(id: "act:discard", section: "Actions", title: "Discard All Changes…",
                                    subtitle: "discard", icon: "arrow.uturn.backward") {
                model.activeSheet = .discard(model.localChanges)
            })
        }
        list += menuActions(model)
        return list.sorted { $0.title < $1.title }
    }
}
