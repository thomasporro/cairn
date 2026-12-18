import AppKit
import GitCore
import SwiftUI

struct WelcomeView: View {
    let model: RepoModel
    var focusFilterToken: Int = 0
    let onOpenRepository: (RepositoryEntry) -> Void
    let onPickRepository: () -> Void
    let onClone: () -> Void

    @State private var selectedID: String?
    @State private var searchText = ""
    @FocusState private var filterFocused: Bool
    @State private var collapsed: Set<String> = []
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var groupToDelete: String?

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

    /// Search shows matching repositories flat, like the C# filter.
    private var nodes: [WelcomeNode] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.welcomeTree }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.path.localizedCaseInsensitiveContains(query)
        }.map(WelcomeNode.repository)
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
                                } else {
                                    filterFocused = false
                                }
                            }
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
                    .gridProbe("toolbar", area: "welcome")

                    List(selection: $selectedID) { Group {
                        rows(nodes)
                    }.zoomedListRows() }
                    .listStyle(.inset)
                    .dropDestination(for: String.self) { paths, _ in
                        paths.forEach { model.moveRecentRepository(path: $0, toGroup: nil) }
                        return !paths.isEmpty
                    }
                    .gridProbe("list", area: "welcome")
                    .onKeyPress(.return) {
                        if let id = selectedID,
                           let entry = entries.first(where: { $0.id == id }),
                           entry.exists {
                            onOpenRepository(entry)
                            return .handled
                        }
                        return .ignored
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: Layout.welcomeMaxWidth, maxHeight: .infinity)
                .gridArea("welcome", inset: Space.margin)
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

    private func rows(_ nodes: [WelcomeNode]) -> AnyView {
        AnyView(ForEach(nodes) { node in
            switch node {
            case .group(let path, let children):
                DisclosureGroup(isExpanded: Binding(
                    get: { !collapsed.contains(path) },
                    set: { if $0 { collapsed.remove(path) } else { collapsed.insert(path) } }
                )) {
                    rows(children)
                } label: {
                    groupRow(path: path, name: node.name)
                }
            case .repository(let entry):
                repositoryRow(entry)
            }
        })
    }

    private func groupRow(path: String, name: String) -> some View {
        Label(name, systemImage: "folder")
            .fontWeight(.medium)
            .padding(.vertical, Space.xs)
            .contentShape(Rectangle())
            .tag(node: "group:\(path)")
            .dropDestination(for: String.self) { paths, _ in
                paths.forEach { model.moveRecentRepository(path: $0, toGroup: path) }
                return !paths.isEmpty
            }
            .contextMenu {
                Button("New Group…") { ask(.newGroup(parent: path)) }
                Button("Rename…") { ask(.renameGroup(path), text: name) }
                Divider()
                Button("Delete Group…", role: .destructive) { groupToDelete = path }
            }
            .accessibilityLabel("Group \(name)")
    }

    private func repositoryRow(_ entry: RepositoryEntry) -> some View {
        let exists = entry.exists
        return HStack(spacing: Space.md) {
            Image(systemName: exists ? "folder.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(exists ? Palette.accent : SemanticColor.warning)
                .frame(width: Layout.welcomeIconWidth)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .fontWeight(.medium)
                    .foregroundStyle(exists ? .primary : .secondary)
                    .lineLimit(1)
                HStack(spacing: Space.sm) {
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

            Spacer()

            if !exists {
                Button("Remove from List") {
                    model.removeRecentRepository(entry)
                }
                .zoomedButtonStyle(.borderless)
                .controlSize(.small)
            }
        }
        .padding(.vertical, Space.xs)
        .contentShape(Rectangle())
        .opacity(exists ? 1.0 : 0.7)
        .tag(node: entry.id)
        .draggable(entry.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(exists ? "\(entry.name), \(entry.path)" : "\(entry.name), \(entry.path), Folder not found")
        .simultaneousGesture(
            TapGesture().onEnded {
                selectedID = entry.id
                if exists {
                    onOpenRepository(entry)
                }
            }
        )
        .contextMenu {
            if exists {
                Button("Open Repository…") {
                    onOpenRepository(entry)
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                }
                Divider()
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
