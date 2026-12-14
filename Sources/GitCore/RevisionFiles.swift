import Foundation

/// A file or folder in a commit's tree (C# `Models/Object.cs`, `ViewModels/RevisionFileTreeNode.cs`).
public struct RevisionTreeNode: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case blob, tree, commit }
    public let path: String
    public let kind: Kind
    public var children: [RevisionTreeNode]?

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
}

/// Tree listing and file content at a revision (C# `QueryRevisionObjects`, `QueryFileContent`, `SaveRevisionFile`).
public enum RevisionFiles {
    public static func treeArgs(revision: String) -> [String] {
        ["ls-tree", "-r", "-t", revision]
    }

    /// Parses `ls-tree -r -t` (`<mode> <type> <sha>\t<path>`) into a tree, folders first then by name.
    /// shortcut: loads the whole tree at once; switch to per-folder `ls-tree` if huge repos feel slow.
    public static func parseTree(_ output: String) -> [RevisionTreeNode] {
        var childrenOf: [String: [RevisionTreeNode]] = [:]
        var kinds: [String: RevisionTreeNode.Kind] = [:]
        var order: [String] = []
        for line in output.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let meta = line[..<tab].split(separator: " ")
            guard meta.count >= 2, let kind = RevisionTreeNode.Kind(rawValue: String(meta[1])) else { continue }
            let path = String(line[line.index(after: tab)...])
            kinds[path] = kind
            order.append(path)
        }
        func build(_ path: String) -> RevisionTreeNode {
            let kind = kinds[path] ?? .blob
            return RevisionTreeNode(path: path, kind: kind, children: kind == .tree ? (childrenOf[path] ?? []) : nil)
        }
        // Deepest paths first so each folder's children exist before the folder is built.
        for path in order.sorted(by: { $0.filter { $0 == "/" }.count > $1.filter { $0 == "/" }.count }) {
            let parent = (path as NSString).deletingLastPathComponent
            childrenOf[parent, default: []].append(build(path))
        }
        func sort(_ nodes: [RevisionTreeNode]) -> [RevisionTreeNode] {
            nodes.map { node in
                var node = node
                node.children = node.children.map(sort)
                return node
            }.sorted { l, r in
                if (l.kind == .tree) != (r.kind == .tree) { return l.kind == .tree }
                return NumericSort.compare(l.name, r.name) < 0
            }
        }
        return sort(childrenOf[""] ?? [])
    }

    public static func tree(revision: String, in repo: URL) async throws -> [RevisionTreeNode] {
        parseTree(try await Git.run(treeArgs(revision: revision), in: repo))
    }

    /// Raw bytes of `path` at `revision`.
    public static func data(revision: String, path: String, in repo: URL) async throws -> Data {
        let out = try await Git.runCapture(["show", "\(revision):\(path)"], in: repo)
        guard out.exitCode == 0 else {
            throw GitError(message: out.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return out.stdoutData
    }

    /// Writes `path` at `revision` to `destination` (C# `Commands/SaveRevisionFile.cs`).
    public static func save(revision: String, path: String, to destination: URL, in repo: URL) async throws {
        try await data(revision: revision, path: path, in: repo).write(to: destination, options: .atomic)
    }

    /// Git's own heuristic: a NUL byte in the first 8000 bytes means binary.
    public static func isBinary(_ data: Data) -> Bool {
        data.prefix(8000).contains(0)
    }
}
