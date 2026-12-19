import AppKit
import GitCore
import SwiftUI

struct WelcomeView: View {
    let model: RepoModel
    var focusFilterToken: Int = 0
    let onOpenRepository: (RepositoryEntry) -> Void
    let onPickRepository: () -> Void
    let onClone: () -> Void
    /// Set when shown in the New Tab sheet: no Organize menu, and Escape on an empty filter closes it.
    var onCancel: (() -> Void)? = nil

    @State private var selectedID: String?
    @State private var searchText = ""
    @FocusState private var filterFocused: Bool
    @State private var collapsed: Set<String> = []
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var groupToDelete: String?
    @State private var recentExpanded = true
    @State private var allExpanded = true

    /// The name sheet's purpose: new group (in a parent), rename group, or rename repository.
    enum NamePrompt: Identifiable {
        case newGroup(parent: String?)
        case renameGroup(String)
        case renameRepository(RepositoryEntry)

        var id: String {
            switch self {
            case .newGroup(let parent): "new:\(parent ?? "")"
            case .renameGroup(let path): "group:\(path)"
            case .renameRepository(let entry): "repo:\(entry.path)"
            }
        }

        var title: String {
            switch self {
            case .newGroup: "New Group"
            case .renameGroup: "Rename Group"
            case .renameRepository: "Rename Repository"
            }
        }
    }

    private var entries: [RepositoryEntry] { model.recentRepositories }

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Search shows matching repositories flat, like the C# filter.
    private func nodes(heads: [String: RepositoryHead]) -> [WelcomeNode] {
        guard !query.isEmpty else { return model.welcomeTree(heads: heads) }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.path.localizedCaseInsensitiveContains(query) ||
            (heads[$0.path]?.branch.localizedCaseInsensitiveContains(query) ?? false)
        }.map(WelcomeNode.repository)
    }

    /// Recent is left out when it would repeat the whole list.
    private var recent: [RepositoryEntry] {
        guard query.isEmpty else { return [] }
        let recent = RepositoryGroups.recent(entries, limit: Self.recentLimit)
        return entries.count > Self.recentLimit ? recent : []
    }

    private static let recentLimit = 5
    private static let recentTagPrefix = "recent:"
    private var isSheet: Bool { onCancel != nil }

    /// The repository a list row's tag stands for (Recent rows carry a prefix).
    static func entry(forTag tag: String?, in entries: [RepositoryEntry]) -> RepositoryEntry? {
        guard let tag else { return nil }
        let id = tag.hasPrefix(recentTagPrefix) ? String(tag.dropFirst(recentTagPrefix.count)) : tag
        return entries.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            if entries.isEmpty && model.recentGroups.isEmpty {
                ContentUnavailableView {
                    Label("No Repositories", systemImage: "externaldrive")
                } actions: {
                    HStack(spacing: Space.md) {
                        Button("Open Repository…", action: onPickRepository)
                            .zoomedButtonStyle(.glassProminent)
                        Button("Clone Repository…", action: onClone)
                            .buttonStyle(.secondaryGlass)
                        Button("Scan Folder…", action: scanFolder)
                            .buttonStyle(.secondaryGlass)
                    }
                }
                .zoomedEmptyState()
            } else {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        TextField("Filter repositories…", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .focused($filterFocused)
                            .onChange(of: focusFilterToken) { _, _ in
                                filterFocused = true
                            }
                            .onExitCommand {
                                if !searchText.isEmpty {
                                    searchText = ""
                                } else if let onCancel {
                                    onCancel()
                                } else {
                                    filterFocused = false
                                }
                            }
                        if !isSheet {
                            Menu {
                                Button("New Group…") { ask(.newGroup(parent: nil)) }
                                Button("Scan Folder for Repositories…", action: scanFolder)
                            } label: {
                                ZoomedControlLabel(title: "Organize", systemImage: "folder.badge.plus")
                            }
                            .fixedSize()
                            .help("Add a group or find repositories in a folder")
                            Button("Clone Repository…", action: onClone)
                                .buttonStyle(.secondaryGlass)
                            Button("Open Repository…", action: onPickRepository)
                                .zoomedButtonStyle(.glassProminent)
                        }
                    }
                    .gridProbe("toolbar", area: isSheet ? "welcomeSheet" : "welcome")

                    let heads = model.welcomeHeads
                    let worktrees = model.welcomeWorktrees(heads: heads)
                    let recent = recent
                    List(selection: $selectedID) { Group {
                        if isSheet {
                            sheetSections(recent: recent, heads: heads, worktrees: worktrees)
                        } else if recent.isEmpty {
                            rows(nodes(heads: heads), heads: heads, worktrees: worktrees)
                        } else {
                            Section {
                                ForEach(recent) { entry in
                                    repositoryRow(entry, head: heads[entry.path], tag: Self.recentTagPrefix + entry.id)
                                }
                            } header: {
                                SidebarSectionTitle(title: "Recent", systemImage: "clock")
                            }
                            Section {
                                rows(nodes(heads: heads), heads: heads, worktrees: worktrees)
                            } header: {
                                SidebarSectionTitle(title: "All Repositories", systemImage: "square.stack.3d.up")
                            }
                        }
                    }.zoomedListRows(sidebar: isSheet) }
                    .modifier(SheetListCard(enabled: isSheet))
                    .dropDestination(for: String.self) { paths, _ in
                        paths.forEach { model.moveRecentRepository(path: $0, toGroup: nil) }
                        return !paths.isEmpty
                    }
                    .gridProbe("list", area: isSheet ? "welcomeSheet" : "welcome")
                    .onKeyPress(.return) {
                        if let entry = Self.entry(forTag: selectedID, in: entries), entry.exists {
                            onOpenRepository(entry)
                            return .handled
                        }
                        return .ignored
                    }
                }
                .padding(isSheet ? 0 : Space.margin)
                .frame(maxWidth: isSheet ? .infinity : Layout.welcomeMaxWidth, maxHeight: .infinity)
                .gridArea(isSheet ? "welcomeSheet" : "welcome", inset: isSheet ? 0 : Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Cairn")
        .noInitialFocus()
        .sheet(item: $prompt) { prompt in
            namePromptSheet(prompt)
        }
        .confirmationDialog(
            "Delete group “\(groupToDelete.map { String($0.split(separator: "/").last ?? "") } ?? "")”?",
            isPresented: Binding(get: { groupToDelete != nil }, set: { if !$0 { groupToDelete = nil } })
        ) {
            Button("Delete Group", role: .destructive) {
                if let groupToDelete { model.deleteGroup(groupToDelete) }
            }
        } message: {
            Text("Its repositories are removed from this list. Folders on disk are not touched.")
        }
    }

    /// The New Tab sheet groups the list like the branch sidebar: collapsible sections with a count.
    @ViewBuilder
    private func sheetSections(
        recent: [RepositoryEntry], heads: [String: RepositoryHead], worktrees: [String: [RepositoryEntry]]
    ) -> some View {
        if !recent.isEmpty {
            DisclosureGroup(isExpanded: $recentExpanded) {
                ForEach(recent) { entry in
                    repositoryRow(entry, head: heads[entry.path], tag: Self.recentTagPrefix + entry.id)
                }
            } label: {
                SidebarSectionHeader(title: "Recent", systemImage: "clock", countText: "\(recent.count)",
                                     onToggle: { recentExpanded.toggle() })
            }
        }
        let shown = nodes(heads: heads)
        DisclosureGroup(isExpanded: query.isEmpty ? $allExpanded : .constant(true)) {
            rows(shown, heads: heads, worktrees: worktrees)
        } label: {
            SidebarSectionHeader(title: query.isEmpty ? "All Repositories" : "Matches", systemImage: "square.stack.3d.up",
                                 countText: "\(query.isEmpty ? entries.count : shown.count)",
                                 onToggle: { if query.isEmpty { allExpanded.toggle() } })
        }
    }

    /// One line plus a caption, like a sidebar row: branch (or worktree, or a missing folder) under the name.
    private func compactRowContent(
        _ entry: RepositoryEntry, title: String, head: RepositoryHead?, exists: Bool
    ) -> some View {
        let detail: String = if !exists {
            "Folder not found"
        } else if let main = head?.worktreeOf {
            "Worktree of \(URL(fileURLWithPath: main).lastPathComponent)"
        } else if let head {
            head.isDetached ? "Detached at \(head.branch)" : head.branch
        } else {
            abbreviatingHome(entry.path)
        }
        return HStack(spacing: Space.xs) {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .foregroundStyle(exists ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail)
                        .font(.scaled(.caption))
                        .foregroundStyle(exists ? AnyShapeStyle(.secondary) : AnyShapeStyle(SemanticColor.warning))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } icon: {
                Image(systemName: exists ? "folder.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(exists ? Palette.accent : SemanticColor.warning)
            }
            .help(entry.path)
            Spacer(minLength: Space.md)
            if let lastOpened = entry.lastOpened {
                Text(lastOpened, format: .relative(presentation: .named))
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Last opened \(lastOpened.formatted(date: .abbreviated, time: .shortened))")
            }
            if !exists {
                Button("Remove from List", role: .destructive) {
                    model.removeRecentRepository(entry)
                }
                .zoomedButtonStyle(.borderless)
                .foregroundStyle(SemanticColor.error)
                .controlSize(.small)
            }
        }
    }

    private func rows(
        _ nodes: [WelcomeNode], heads: [String: RepositoryHead], worktrees: [String: [RepositoryEntry]]
    ) -> AnyView {
        AnyView(ForEach(nodes) { node in
            switch node {
            case .group(let path, let children):
                DisclosureGroup(isExpanded: Binding(
                    get: { !collapsed.contains(path) },
                    set: { if $0 { collapsed.remove(path) } else { collapsed.insert(path) } }
                )) {
                    rows(children, heads: heads, worktrees: worktrees)
                } label: {
                    groupRow(path: path, name: node.name)
                }
            case .repository(let entry):
                if let nested = worktrees[entry.path], query.isEmpty {
                    DisclosureGroup(isExpanded: Binding(
                        get: { !collapsed.contains(entry.path) },
                        set: { if $0 { collapsed.remove(entry.path) } else { collapsed.insert(entry.path) } }
                    )) {
                        ForEach(nested) { repositoryRow($0, head: heads[$0.path]) }
                    } label: {
                        repositoryRow(entry, head: heads[entry.path])
                    }
                } else {
                    repositoryRow(entry, head: heads[entry.path])
                }
            }
        })
    }

    private func groupRow(path: String, name: String) -> some View {
        Label(name, systemImage: "folder")
            .fontWeight(.medium)
            .padding(.vertical, Space.xs)
            .contentShape(Rectangle())
            .listRowSeparator(.hidden)
            .tag(node: "group:\(path)")
            .dropDestination(for: String.self) { paths, _ in
                paths.forEach { model.moveRecentRepository(path: $0, toGroup: path) }
                return !paths.isEmpty
            }
            .contextMenu {
                let inGroup = entries.filter { $0.exists && ($0.group == path || $0.group?.hasPrefix(path + "/") == true) }
                Button("Open All") { inGroup.forEach(onOpenRepository) }
                    .disabled(inGroup.isEmpty)
                Divider()
                Button("New Group…") { ask(.newGroup(parent: path)) }
                Button("Rename…") { ask(.renameGroup(path), text: name) }
                Divider()
                Button("Delete Group…", role: .destructive) { groupToDelete = path }
            }
            .accessibilityLabel("Group \(name)")
    }

    private func repositoryRow(_ entry: RepositoryEntry, head: RepositoryHead?, tag: String? = nil) -> some View {
        let exists = entry.exists
        let tag = tag ?? entry.id
        let isWorktree = head?.worktreeOf != nil
        // A worktree's folder is often a generated id; its branch says what it is, unless the user renamed it.
        let title = isWorktree && entry.name == entry.url.lastPathComponent ? head!.branch : entry.name
        return Group { if isSheet {
            compactRowContent(entry, title: title, head: head, exists: exists)
        } else { HStack(spacing: Space.md) {
            Image(systemName: exists ? "folder.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(exists ? Palette.accent : SemanticColor.warning)
                .frame(width: Layout.welcomeIconWidth)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.medium)
                    .foregroundStyle(exists ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: Space.sm) {
                    if let main = head?.worktreeOf {
                        Text("Worktree of \(URL(fileURLWithPath: main).lastPathComponent)")
                            .font(.scaled(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    Text(abbreviatingHome(entry.path))
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !exists {
                        Text("Folder not found")
                            .font(.scaled(.caption))
                            .foregroundStyle(SemanticColor.warning)
                    }
                }
            }
            .help(entry.path)

            Spacer(minLength: Space.md)

            Group {
                if let head, !isWorktree {
                    RefBadgeView(name: head.branch, kind: .localBranch, isSelected: selectedID == tag)
                        .help(head.isDetached ? "Detached at \(head.branch)" : "Current branch")
                } else {
                    Color.clear
                }
            }
            .font(.scaled(.caption))
            .foregroundStyle(.secondary)
            .frame(width: Layout.welcomeBranchWidth, alignment: .leading)

            Group {
                if let lastOpened = entry.lastOpened {
                    Text(lastOpened, format: .relative(presentation: .named))
                        .help("Last opened \(lastOpened.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Color.clear
                }
            }
            .font(.scaled(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: Layout.welcomeDateWidth, alignment: .trailing)

            if !exists {
                Button("Remove from List", role: .destructive) {
                    model.removeRecentRepository(entry)
                }
                .zoomedButtonStyle(.borderless)
                .foregroundStyle(SemanticColor.error)
                .controlSize(.small)
            }
        } } }
        .padding(.vertical, isSheet ? 0 : Space.xs)
        .contentShape(Rectangle())
        .listRowSeparator(.hidden)
        .opacity(exists ? 1.0 : 0.7)
        .tag(node: tag)
        .draggable(entry.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(entry, title: title, head: head, exists: exists))
        .accessibilityAddTraits(exists ? .isButton : [])
        .accessibilityAction { if exists { onOpenRepository(entry) } }
        .simultaneousGesture(
            TapGesture().onEnded {
                selectedID = tag
                if exists {
                    onOpenRepository(entry)
                }
            }
        )
        .contextMenu {
            if exists {
                Button("Open Repository") {
                    onOpenRepository(entry)
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                }
                Button("Open in Terminal") {
                    AppSettings.shared.openInTerminal(entry.url)
                }
                Divider()
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.path, forType: .string)
            }
            Menu("Move to Group") {
                Button("Top Level") { model.moveRecentRepository(path: entry.path, toGroup: nil) }
                    .disabled(entry.group == nil)
                ForEach(model.allWelcomeGroups, id: \.self) { group in
                    Button(group) { model.moveRecentRepository(path: entry.path, toGroup: group) }
                        .disabled(entry.group == group)
                }
            }
            Button("Rename…") { ask(.renameRepository(entry), text: entry.name) }
            Divider()
            Button("Remove from List", role: .destructive) {
                model.removeRecentRepository(entry)
            }
        }
    }

    private func accessibilityLabel(_ entry: RepositoryEntry, title: String, head: RepositoryHead?, exists: Bool) -> String {
        var parts = [title]
        if let head { parts.append(head.worktreeOf != nil ? "worktree" : "branch \(head.branch)") }
        if let lastOpened = entry.lastOpened {
            parts.append("opened \(lastOpened.formatted(.relative(presentation: .named)))")
        }
        parts.append(entry.path)
        if !exists { parts.append("Folder not found") }
        return parts.joined(separator: ", ")
    }

    private func namePromptSheet(_ prompt: NamePrompt) -> some View {
        SheetShell(
            title: prompt.title,
            symbol: "pencil.circle.fill",
            width: Layout.compactSheetWidth,
            gridArea: "namePromptSheet",
            onCancel: { self.prompt = nil }
        ) {
            SheetSection {
                TextField("Name", text: $promptText)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commit(prompt) }
                    .padding(Space.md)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { self.prompt = nil }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
            Button("Save") { commit(prompt) }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(promptText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func ask(_ prompt: NamePrompt, text: String = "") {
        promptText = text
        self.prompt = prompt
    }

    private func commit(_ prompt: NamePrompt) {
        switch prompt {
        case .newGroup(let parent): model.createGroup(named: promptText, in: parent)
        case .renameGroup(let path): model.renameGroup(path, to: promptText)
        case .renameRepository(let entry): model.renameRecentRepository(path: entry.path, to: promptText)
        }
        self.prompt = nil
    }

    private func scanFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a folder to search for repositories (up to 5 levels deep)."
        panel.prompt = "Scan"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.scanForRepositories(in: url) }
    }

    private func abbreviatingHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

private extension View {
    func tag(node id: String) -> some View { tag(Optional(id)) }
}

/// In the New Tab sheet the list sits in a card, like the other sheets' sections, and looks like the sidebar.
private struct SheetListCard: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            SheetSection {
                content
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .frame(height: Layout.sheetListHeight)
            }
        } else {
            content.listStyle(.inset)
        }
    }
}
