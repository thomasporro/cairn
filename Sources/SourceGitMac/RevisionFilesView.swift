import AppKit
import GitCore
import SwiftUI
import UniformTypeIdentifiers

/// "Files" tab of commit details: lazy per-folder file tree and a preview of the selected file as it was
/// (C# `Views/RevisionFiles.axaml`).
struct RevisionFilesView: View {
    @Bindable var model: RepoModel
    let revision: String

    private struct TreeRow: Identifiable {
        let node: RevisionTreeNode
        let depth: Int
        var id: String { node.path }
    }

    @State private var rootNodes: [RevisionTreeNode]?
    @State private var childrenByFolder: [String: [RevisionTreeNode]] = [:]
    @State private var expandedFolders: Set<String> = []
    @State private var loadingFolders: Set<String> = []
    @State private var errorMessage: String?

    @State private var searchQuery = ""
    @State private var cachedAllPaths: [String]?
    @State private var isLoadingSearch = false
    @State private var filteredNodes: [RevisionTreeNode] = []

    private var isFiltering: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var visibleRows: [TreeRow] {
        if isFiltering {
            return filteredNodes.map { TreeRow(node: $0, depth: 0) }
        }
        guard let rootNodes else { return [] }
        var rows: [TreeRow] = []
        func append(_ nodes: [RevisionTreeNode], depth: Int) {
            for node in nodes {
                rows.append(TreeRow(node: node, depth: depth))
                if node.kind == .tree && expandedFolders.contains(node.path),
                   let children = childrenByFolder[node.path] {
                    append(children, depth: depth + 1)
                }
            }
        }
        append(rootNodes, depth: 0)
        return rows
    }

    private var selectedNode: RevisionTreeNode? {
        guard let selectedPath = model.selectedRevisionFile else { return nil }
        if isFiltering, let hit = filteredNodes.first(where: { $0.path == selectedPath }) {
            return hit
        }
        if let rootNodes, let hit = rootNodes.first(where: { $0.path == selectedPath }) {
            return hit
        }
        let parent = parentDirectory(of: selectedPath)
        if let siblings = childrenByFolder[parent], let hit = siblings.first(where: { $0.path == selectedPath }) {
            return hit
        }
        return nil
    }

    var body: some View {
        VSplitView {
            VStack(spacing: 0) {
                filterBar
                Divider()
                treeList
            }
            .frame(minHeight: Layout.commitFilesMinHeight, idealHeight: Layout.commitFilesIdealHeight)
            Group {
                if let node = selectedNode, node.kind != .tree {
                    RevisionFilePreview(model: model, revision: revision, node: node)
                        .id("\(revision):\(node.path)")
                } else {
                    ContentUnavailableView("No File Selected", systemImage: "doc")
                }
            }
            .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
        }
        .task(id: revision) { await loadRoot() }
        .task(id: "\(revision)|\(searchQuery)") { await updateFilter() }
        .onChange(of: model.selectedRevisionFile) { _, newPath in
            guard let newPath else { return }
            Task { await revealAncestors(of: newPath) }
            if QuickLookController.shared.isVisible,
               let node = selectedNode, node.kind == .blob, let repoURL = model.url {
                QuickLookController.shared.updateRevisionFileIfVisible(revision: revision, path: node.path, in: repoURL)
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter files…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
            if isLoadingSearch {
                ProgressView()
                    .controlSize(.mini)
            } else if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear file filter")
                .accessibilityLabel("Clear file filter")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(.bar)
    }

    @ViewBuilder
    private var treeList: some View {
        if let errorMessage {
            ContentUnavailableView("Files Unavailable", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
        } else if rootNodes != nil {
            if isFiltering && !isLoadingSearch && filteredNodes.isEmpty {
                ContentUnavailableView("No Matching Files", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(visibleRows, selection: $model.selectedRevisionFile) { row in
                    rowView(row)
                        .tag(row.id)
                        .contextMenu {
                            if row.node.kind == .blob {
                                Button("Quick Look") {
                                    if let repoURL = model.url {
                                        QuickLookController.shared.previewRevisionFile(revision: revision, path: row.node.path, in: repoURL)
                                    }
                                }
                                Divider()
                                Button("Save As…") { RevisionFilePreview.saveAs(model: model, revision: revision, path: row.node.path) }
                                Button("File History") { model.activeSheet = .fileHistory(path: row.node.path, isDirectory: false) }
                                Button("Blame") { model.activeSheet = .blame(path: row.node.path, revision: revision) }
                            } else if row.node.kind == .tree {
                                Button("Folder History") { model.activeSheet = .fileHistory(path: row.node.path, isDirectory: true) }
                            }
                        }
                }
                .listStyle(.inset)
                .onKeyPress(.space) {
                    guard !QuickLookController.isTextInputFocused() else { return .ignored }
                    guard let node = selectedNode, node.kind == .blob, let repoURL = model.url else {
                        return .ignored
                    }
                    QuickLookController.shared.toggleRevisionFile(revision: revision, path: node.path, in: repoURL)
                    return .handled
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rowView(_ row: TreeRow) -> some View {
        let node = row.node
        let isExpanded = expandedFolders.contains(node.path)
        let isLoading = loadingFolders.contains(node.path)

        return HStack(spacing: Space.xs) {
            if !isFiltering {
                if node.kind == .tree {
                    Button {
                        toggleFolder(node.path)
                    } label: {
                        Group {
                            if isLoading {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: Space.md, height: Space.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")
                } else {
                    Color.clear
                        .frame(width: Space.md, height: Space.md)
                }
            }

            Image(systemName: icon(for: node, isExpanded: isExpanded))
                .foregroundStyle(node.kind == .tree ? .secondary : .primary)
                .frame(width: Space.lg)

            Text(isFiltering ? node.path : node.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(node.path)
        }
        .padding(.leading, CGFloat(row.depth) * Space.lg)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if node.kind == .tree {
                toggleFolder(node.path)
            }
        }
    }

    private func icon(for node: RevisionTreeNode, isExpanded: Bool) -> String {
        switch node.kind {
        case .tree: isExpanded ? "folder.fill" : "folder"
        case .commit: "shippingbox"
        case .blob: RevisionFilePreview.isImage(node.path) ? "photo" : "doc.text"
        }
    }

    private func parentDirectory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    private func toggleFolder(_ path: String) {
        if expandedFolders.contains(path) {
            expandedFolders.remove(path)
            return
        }
        expandedFolders.insert(path)
        if childrenByFolder[path] == nil {
            Task { await loadFolder(path) }
        }
    }

    private func loadRoot() async {
        guard let url = model.url else { return }
        rootNodes = nil
        childrenByFolder = [:]
        expandedFolders = []
        loadingFolders = []
        cachedAllPaths = nil
        filteredNodes = []
        errorMessage = nil

        do {
            let loaded = try await RevisionFiles.directory(revision: revision, path: "", in: url)
            guard !Task.isCancelled else { return }
            rootNodes = loaded
            if let selectedPath = model.selectedRevisionFile {
                await revealAncestors(of: selectedPath)
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
        }
    }

    private func loadFolder(_ path: String) async {
        guard let url = model.url, childrenByFolder[path] == nil, !loadingFolders.contains(path) else { return }
        let targetRevision = revision
        loadingFolders.insert(path)
        defer { loadingFolders.remove(path) }
        do {
            let children = try await RevisionFiles.directory(revision: targetRevision, path: path, in: url)
            guard !Task.isCancelled, targetRevision == revision else { return }
            childrenByFolder[path] = children
        } catch {
            guard !Task.isCancelled, targetRevision == revision else { return }
            expandedFolders.remove(path)
        }
    }

    private func revealAncestors(of path: String) async {
        let ancestors = RevisionFiles.ancestorDirectories(of: path)
        for dir in ancestors {
            expandedFolders.insert(dir)
            if childrenByFolder[dir] == nil {
                await loadFolder(dir)
            }
        }
    }

    private func updateFilter() async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            filteredNodes = []
            isLoadingSearch = false
            return
        }
        guard let url = model.url else { return }
        let targetRevision = revision

        // Debounce slightly while typing before scanning all paths.
        if cachedAllPaths == nil {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, targetRevision == revision else { return }
        }

        if cachedAllPaths == nil {
            isLoadingSearch = true
            do {
                let paths = try await RevisionFiles.allFilePaths(revision: targetRevision, in: url)
                guard !Task.isCancelled, targetRevision == revision else { return }
                cachedAllPaths = paths
            } catch {
                guard !Task.isCancelled, targetRevision == revision else { return }
                isLoadingSearch = false
                filteredNodes = []
                return
            }
            isLoadingSearch = false
        }

        guard let allPaths = cachedAllPaths else { return }
        let matches = await Task.detached(priority: .userInitiated) {
            RevisionFiles.filterPaths(allPaths, query: query)
        }.value
        guard !Task.isCancelled, targetRevision == revision else { return }
        filteredNodes = matches
    }
}

/// Text (highlighted), image, binary size, or submodule commit for one file at a revision.
struct RevisionFilePreview: View {
    var model: RepoModel
    let revision: String
    let node: RevisionTreeNode

    private enum Content {
        case text(AttributedString)
        case image(NSImage, bytes: Int)
        case binary(bytes: Int)
        case submodule
    }

    @State private var content: Content?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(node.path).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(node.path)
                Spacer()
                if node.kind == .blob {
                    Button("Save As…") { Self.saveAs(model: model, revision: revision, path: node.path) }
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            body(for: content)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Surface.editor)
        }
        .task { await load() }
    }

    @ViewBuilder
    private func body(for content: Content?) -> some View {
        switch content {
        case .text(let text):
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(Space.md)
            }
            .defaultScrollAnchor(.topLeading)
        case .image(let image, let bytes):
            VStack(spacing: Space.sm) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                Text("\(Int(image.size.width)) × \(Int(image.size.height)) · \(Self.format(bytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(Space.lg)
        case .binary(let bytes):
            ContentUnavailableView("Binary File", systemImage: "doc.zipper", description: Text(Self.format(bytes)))
        case .submodule:
            ContentUnavailableView("Submodule", systemImage: "shippingbox", description: Text("Commit of a submodule at this revision."))
        case nil:
            if let errorMessage {
                ContentUnavailableView("Preview Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else {
                ProgressView()
            }
        }
    }

    private static let textPreviewCache = AsyncLRUCache<String, AttributedString>(capacity: 48)

    private func load() async {
        guard let url = model.url else { return }
        if node.kind == .commit {
            content = .submodule
            return
        }
        let cacheKey = "\(url.path)|\(revision)|\(node.path)"
        if let cached = await Self.textPreviewCache.get(cacheKey) {
            guard !Task.isCancelled else { return }
            content = .text(cached)
            return
        }
        do {
            let data = try await RevisionFiles.data(revision: revision, path: node.path, in: url)
            guard !Task.isCancelled else { return }
            if Self.isImage(node.path), let image = NSImage(data: data) {
                content = .image(image, bytes: data.count)
            } else if RevisionFiles.isBinary(data) {
                content = .binary(bytes: data.count)
            } else {
                let filePath = node.path
                let highlighted = await Task.detached(priority: .userInitiated) {
                    SyntaxHighlighter.highlight(String(decoding: data, as: UTF8.self), path: filePath)
                }.value
                guard !Task.isCancelled else { return }
                await Self.textPreviewCache.set(cacheKey, value: highlighted)
                content = .text(highlighted)
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
        }
    }

    nonisolated static func isImage(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        return UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
    }

    nonisolated static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    @MainActor
    static func saveAs(model: RepoModel, revision: String, path: String) {
        guard let url = model.url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await RevisionFiles.save(revision: revision, path: path, to: destination, in: url)
            } catch {
                model.error = "\(error)"
            }
        }
    }
}
