import Foundation

/// A node in a compacted directory tree of changed files (commit changes, local changes, or stash changes).
public struct FileChangeTreeNode<Item: Sendable>: Identifiable, Sendable {
    public enum Kind: Sendable {
        case folder(fileCount: Int)
        case file(Item)
    }

    public let id: String
    public let name: String
    public let path: String
    public let kind: Kind
    public let children: [FileChangeTreeNode<Item>]

    public init(id: String, name: String, path: String, kind: Kind, children: [FileChangeTreeNode<Item>] = []) {
        self.id = id
        self.name = name
        self.path = path
        self.kind = kind
        self.children = children
    }
}

/// One visible row in a flattened file-change tree, ready for a SwiftUI `List`.
public struct FileChangeTreeRow<Item: Sendable>: Identifiable, Sendable {
    public let node: FileChangeTreeNode<Item>
    public let depth: Int

    public var id: String { node.id }

    public init(node: FileChangeTreeNode<Item>, depth: Int) {
        self.node = node
        self.depth = depth
    }
}

/// Builds and flattens a compacted folder tree for changed-file lists.
public enum FileChangeTree {
    private final class FolderBuilder<Item: Sendable> {
        let name: String
        let path: String
        var folders: [String: FolderBuilder<Item>] = [:]
        var files: [(id: String, name: String, path: String, item: Item)] = []

        init(name: String, path: String) {
            self.name = name
            self.path = path
        }
    }

    /// Groups items by their `/` path segments, optionally compacts single-folder chains
    /// (matching SourceGit `ChangeTreeNode.Build(..., bool compactFolders)`), and sorts folders before files.
    public static func build<Item: Sendable>(
        from items: [Item],
        compactFolders: Bool = true,
        id: (Item) -> String,
        path: (Item) -> String
    ) -> [FileChangeTreeNode<Item>] {
        let root = FolderBuilder<Item>(name: "", path: "")
        for item in items {
            let fullPath = path(item)
            let parts = fullPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard !parts.isEmpty else {
                root.files.append((id: id(item), name: fullPath, path: fullPath, item: item))
                continue
            }

            var current = root
            var currentPath = ""
            if parts.count > 1 {
                for segment in parts.dropLast() {
                    currentPath = currentPath.isEmpty ? segment : "\(currentPath)/\(segment)"
                    if let existing = current.folders[segment] {
                        current = existing
                    } else {
                        let next = FolderBuilder<Item>(name: segment, path: currentPath)
                        current.folders[segment] = next
                        current = next
                    }
                }
            }
            current.files.append((id: id(item), name: parts.last ?? fullPath, path: fullPath, item: item))
        }

        return materializeChildren(of: root, compactFolders: compactFolders)
    }

    /// Flattens the tree in display order, skipping children of any folder whose `path` is in `collapsedFolders`.
    public static func flatten<Item: Sendable>(
        _ roots: [FileChangeTreeNode<Item>],
        collapsedFolders: Set<String>
    ) -> [FileChangeTreeRow<Item>] {
        var rows: [FileChangeTreeRow<Item>] = []
        func append(_ nodes: [FileChangeTreeNode<Item>], depth: Int) {
            for node in nodes {
                rows.append(FileChangeTreeRow(node: node, depth: depth))
                if case .folder = node.kind, !collapsedFolders.contains(node.path) {
                    append(node.children, depth: depth + 1)
                }
            }
        }
        append(roots, depth: 0)
        return rows
    }

    private static func materializeChildren<Item: Sendable>(
        of folder: FolderBuilder<Item>,
        compactFolders: Bool
    ) -> [FileChangeTreeNode<Item>] {
        let sortedFolders = folder.folders.values
            .map { materializeFolder($0, compactFolders: compactFolders) }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.path < rhs.path
            }

        let sortedFiles = folder.files
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.path < rhs.path
            }
            .map { file in
                FileChangeTreeNode(
                    id: file.id,
                    name: file.name,
                    path: file.path,
                    kind: .file(file.item)
                )
            }

        return sortedFolders + sortedFiles
    }

    private static func materializeFolder<Item: Sendable>(
        _ folder: FolderBuilder<Item>,
        compactFolders: Bool
    ) -> FileChangeTreeNode<Item> {
        // Optionally compact chains of single-child folders (e.g. Sources/GitCore/Models).
        var compactedName = folder.name
        var current = folder
        if compactFolders {
            while current.files.isEmpty && current.folders.count == 1,
                  let onlyChild = current.folders.values.first {
                compactedName += "/\(onlyChild.name)"
                current = onlyChild
            }
        }

        let children = materializeChildren(of: current, compactFolders: compactFolders)
        let count = countFiles(in: children)
        return FileChangeTreeNode(
            id: "folder:\(current.path)",
            name: compactedName,
            path: current.path,
            kind: .folder(fileCount: count),
            children: children
        )
    }

    private static func countFiles<Item: Sendable>(in nodes: [FileChangeTreeNode<Item>]) -> Int {
        var total = 0
        for node in nodes {
            switch node.kind {
            case .folder(let count):
                total += count
            case .file:
                total += 1
            }
        }
        return total
    }
}
