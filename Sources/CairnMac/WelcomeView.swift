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

    private var emptyState: some View {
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
            .fixedSize()
        }
        .zoomedEmptyState()
    }

    /// The filter and the repository list, in a card on the welcome page and in the New Tab sheet.
    private var listContent: some View {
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
                }
            }
            .gridProbe("toolbar", area: isSheet ? "welcomeSheet" : "welcomeList")

            let heads = model.welcomeHeads
            let worktrees = model.welcomeWorktrees(heads: heads)
            List(selection: $selectedID) {
                sheetSections(recent: recent, heads: heads, worktrees: worktrees)
                    .zoomedListRows(sidebar: true)
            }
            .modifier(SheetListCard(height: isSheet ? Layout.sheetListHeight : Layout.welcomeListHeight))
            .dropDestination(for: String.self) { paths, _ in
                paths.forEach { model.moveRecentRepository(path: $0, toGroup: nil) }
                return !paths.isEmpty
            }
            .gridProbe("list", area: isSheet ? "welcomeSheet" : "welcomeList")
            .onChange(of: selectedID) { _, id in
                // A click anywhere on a row opens it; arrow keys only move the selection (Return opens).
                guard let type = NSApp.currentEvent?.type, type == .leftMouseDown || type == .leftMouseUp,
                      let entry = Self.entry(forTag: id, in: entries), entry.exists else { return }
                onOpenRepository(entry)
            }
            .onKeyPress(.return) {
                if let entry = Self.entry(forTag: selectedID, in: entries), entry.exists {
                    onOpenRepository(entry)
                    return .handled
                }
                return .ignored
            }
        }
        .frame(maxWidth: .infinity)
        .gridArea(isSheet ? "welcomeSheet" : "welcomeList", inset: 0)
    }

    /// The top of the welcome page, like Xcode's welcome window: app icon, name, version and the
    /// ways to add a repository. Scan Folder shows here only while the list is empty; later it is
    /// under Organize.
    private var hero: some View {
        VStack(spacing: Space.lg) {
            VStack(spacing: Space.xs) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: Layout.welcomeIconSize, height: Layout.welcomeIconSize)
                    .accessibilityHidden(true)
                Text("Cairn").font(.scaled(.title).weight(.semibold))
                Text("Version \(Bundle.main.versionAndBuild)")
                    .foregroundStyle(.secondary)
            }
            GlassEffectContainer(spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Button("Open Repository…", action: onPickRepository)
                        .zoomedButtonStyle(.glassProminent)
                    Button("Clone Repository…", action: onClone)
                        .buttonStyle(.secondaryGlass)
                    if entries.isEmpty && model.recentGroups.isEmpty {
                        Button("Scan Folder…", action: scanFolder)
                            .buttonStyle(.secondaryGlass)
                    }
                }
                .fixedSize()
            }
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity)
    }

    /// The repository a list row's tag stands for (Recent rows carry a prefix).
    static func entry(forTag tag: String?, in entries: [RepositoryEntry]) -> RepositoryEntry? {
        guard let tag else { return nil }
        let id = tag.hasPrefix(recentTagPrefix) ? String(tag.dropFirst(recentTagPrefix.count)) : tag
        return entries.first { $0.id == id }
    }

    private var isEmpty: Bool { entries.isEmpty && model.recentGroups.isEmpty }

    var body: some View {
        Group {
            if isSheet {
                if isEmpty { emptyState } else { listContent }
            } else {
                // The whole welcome window is this dialog, like Xcode's.
                VStack(spacing: Space.lg) {
                    hero
                    if !isEmpty { listContent }
                }
                .padding(Space.margin)
                .frame(width: Layout.wideSheetWidth)
                .gridArea("welcome", inset: Space.margin)
                .fixedSize()
                .background(WelcomeWindowStyle())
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
        // The welcome page has room for larger text than the New Tab sheet.
        let small: Font = isSheet ? .scaled(.caption) : .scaled(.callout)
        return HStack(spacing: Space.xs) {
            Label {
                VStack(alignment: .leading, spacing: isSheet ? 0 : 2) {
                    Text(title)
                        .fontWeight(isSheet ? nil : .medium)
                        .foregroundStyle(exists ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail)
                        .font(small)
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
                    .font(small)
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
        .padding(.vertical, isSheet ? 0 : Space.xs)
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
        return compactRowContent(entry, title: title, head: head, exists: exists)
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
    let height: CGFloat
    func body(content: Content) -> some View {
        SheetSection {
            content
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .frame(height: height)
        }
    }
}
