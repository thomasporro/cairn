import GitCore
import SwiftUI

/// Changed files as a tree or a list with a filter, beside or above what `detail` shows of the selected one.
/// Next and Previous Changed File step through it.
struct ChangedFilesPane<Accessory: View, FileMenu: View, Detail: View>: View {
    let model: RepoModel
    let files: [FileChange]
    @Binding var selection: FileChange.ID?
    @Binding var filter: String
    /// All folders open again when it changes.
    let resetID: String?
    let isVerticalSplit: Bool
    /// Runs on the selected file.
    var onMark: ((FileChange) -> Void)?
    /// At the end of a row.
    @ViewBuilder let accessory: (FileChange) -> Accessory
    @ViewBuilder let menu: (FileChange) -> FileMenu
    @ViewBuilder let detail: (DiffFileNavigation) -> Detail

    @AppStorage("commitChangesViewMode") private var viewMode: FileChangeViewMode = .tree
    @State private var collapsedFolders: Set<String> = []

    var body: some View {
        let visible = SearchFilters.filterFileChanges(files, query: filter)
        let tree = viewMode == .tree ? FileChangeTree.build(from: visible, id: \.id, path: \.path) : []
        let order = viewMode == .tree ? Self.filesInOrder(tree) : visible
        Group {
            if isVerticalSplit {
                HSplitView {
                    fileList(visible, tree: tree)
                        .frame(
                            minWidth: Layout.commitFilesMinWidth,
                            idealWidth: Layout.commitFilesIdealWidth,
                            maxWidth: Layout.commitFilesMaxWidth,
                            maxHeight: .infinity
                        )
                        .background(SplitPaneWidth(name: "commitFiles", ideal: Layout.commitFilesIdealWidth))
                    detail(navigation(order))
                        .frame(minWidth: Layout.diffMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VSplitView {
                    fileList(visible, tree: tree)
                        .frame(
                            minHeight: Layout.commitFilesMinHeight,
                            idealHeight: Layout.commitFilesIdealHeight,
                            maxHeight: Layout.commitFilesMaxHeight
                        )
                    detail(navigation(order))
                        .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
                }
            }
        }
        .onChange(of: model.nextCommitFileToken) { stepFile(1, in: order) }
        .onChange(of: model.previousCommitFileToken) { stepFile(-1, in: order) }
    }

    private func navigation(_ order: [FileChange]) -> DiffFileNavigation {
        let index = order.firstIndex { $0.id == selection }
        return DiffFileNavigation(
            canGoBack: index.map { $0 > 0 } ?? false,
            canGoForward: index.map { $0 < order.count - 1 } ?? !order.isEmpty,
            step: { stepFile($0, in: order) }
        )
    }

    /// Selects the file after or before the current one, opening collapsed folders around it.
    private func stepFile(_ delta: Int, in order: [FileChange]) {
        guard !order.isEmpty else { return }
        let index = order.firstIndex { $0.id == selection }
        let next = index.map { $0 + delta } ?? (delta > 0 ? 0 : order.count - 1)
        guard order.indices.contains(next) else { return }
        let file = order[next]
        collapsedFolders = collapsedFolders.filter { !file.path.hasPrefix($0 + "/") }
        selection = file.id
    }

    private static func filesInOrder(_ tree: [FileChangeTreeNode<FileChange>]) -> [FileChange] {
        FileChangeTree.flatten(tree, collapsedFolders: []).compactMap { row in
            if case .file(let file) = row.node.kind { file } else { nil }
        }
    }

    private static func folderPaths(_ tree: [FileChangeTreeNode<FileChange>]) -> Set<String> {
        Set(FileChangeTree.flatten(tree, collapsedFolders: []).compactMap { row in
            if case .folder = row.node.kind { row.node.path } else { nil }
        })
    }

    private var isFiltering: Bool {
        !filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func fileList(_ visibleFiles: [FileChange], tree: [FileChangeTreeNode<FileChange>]) -> some View {
        let folders = Self.folderPaths(tree)
        return VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                PaneFieldWell {
                    TextField("Filter files…", text: $filter)
                        .accessibilityLabel("Filter changed files")
                        .onExitCommand {
                            filter = ""
                        }
                    ClearFilterButton(text: $filter)
                }
                if !folders.isEmpty {
                    let canExpand = !collapsedFolders.isEmpty
                    Button(
                        canExpand ? "Expand All" : "Collapse All",
                        systemImage: canExpand ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
                    ) {
                        collapsedFolders = canExpand ? [] : folders
                    }
                    .buttonStyle(.quietIcon)
                    .disabled(isFiltering)
                    .help(canExpand ? "Expand all folders" : "Collapse all folders")
                }
                FileChangeViewModeToggle(mode: $viewMode)
            }
            .paneHeader()
            .gridArea("commitFilter", inset: Space.md)

            ScrollViewReader { proxy in
                Group {
                    if viewMode == .tree {
                        let rows = FileChangeTree.flatten(tree, collapsedFolders: isFiltering ? [] : collapsedFolders)
                        List(rows, selection: $selection) { row in Group {
                            switch row.node.kind {
                            case .folder(let fileCount):
                                FolderTreeRow(
                                    name: row.node.name,
                                    path: row.node.path,
                                    fileCount: fileCount,
                                    depth: row.depth,
                                    isExpanded: isFiltering || !collapsedFolders.contains(row.node.path),
                                    toggle: { toggleFolder(row.node.path) }
                                )
                                .listRowSeparator(.hidden)
                                .contextMenu {
                                    Button("Folder History") {
                                        model.activeSheet = .fileHistory(path: row.node.path, isDirectory: true)
                                    }
                                }

                            case .file(let f):
                                fileRow(f, isInTree: true)
                                    .padding(.leading, FileChangeTree.fileIndent(depth: row.depth, hasFolders: !folders.isEmpty))
                                    .tag(f.id)
                                    .contextMenu { menu(f) }
                            }
                        }.zoomedListRows() }
                        .onChange(of: resetID) { _, _ in
                            collapsedFolders = []
                        }
                    } else {
                        List(visibleFiles, selection: $selection) { f in Group {
                            fileRow(f, isInTree: false)
                            .tag(f.id)
                            .contextMenu { menu(f) }
                        }.zoomedListRows() }
                    }
                }
                .overlay {
                    if isFiltering && visibleFiles.isEmpty {
                        ContentUnavailableView.search(text: filter)
                            .zoomedEmptyState()
                    }
                }
                .fileShortcuts(model) {
                    visibleFiles.filter { $0.id == selection }.map(\.path)
                }
                .onShortcut(.markViewed) {
                    guard let onMark, let file = visibleFiles.first(where: { $0.id == selection }) else { return false }
                    onMark(file)
                    return true
                }
                .onChange(of: selection) { _, file in
                    if let file { proxy.scrollTo(file) }
                }
            }
        }
    }

    private func toggleFolder(_ path: String) {
        if collapsedFolders.contains(path) {
            collapsedFolders.remove(path)
        } else {
            collapsedFolders.insert(path)
        }
    }

    private func fileRow(_ f: FileChange, isInTree: Bool) -> some View {
        HStack(spacing: Space.sm) {
            FileStatusBadge(letter: f.status, color: SemanticColor.forStatus(f.status))
            FileTitleLabel(title: FileTitle(path: f.path, originalPath: f.originalPath), showsFolder: !isInTree)
                .frame(maxWidth: .infinity, alignment: .leading)
            accessory(f)
        }
        .contentShape(Rectangle())
        .selectsOnPress { selection = f.id }
        .listRowSeparator(.hidden)
    }
}
