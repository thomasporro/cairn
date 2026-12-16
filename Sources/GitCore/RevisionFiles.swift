import Foundation

/// A file or folder in a commit's tree (C# `Models/Object.cs`, `ViewModels/RevisionFileTreeNode.cs`).
public struct RevisionTreeNode: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case blob, tree, commit }
    public let path: String
    public let kind: Kind
    public var children: [RevisionTreeNode]?

    public var id: String { path }
    public var name: String {
        if let slash = path.lastIndex(of: "/") {
            return String(path[path.index(after: slash)...])
        }
        return path
    }

    public init(path: String, kind: Kind, children: [RevisionTreeNode]? = nil) {
        self.path = path
        self.kind = kind
        self.children = children
    }
}

/// Tree listing and file content at a revision (C# `QueryRevisionObjects`, `QueryFileContent`, `SaveRevisionFile`).
public enum RevisionFiles {
    public static func treeArgs(revision: String) -> [String] {
        ["ls-tree", "-r", "-t", revision]
    }

    /// Arguments for listing direct children of a single directory (`path == ""` lists the repository root).
    public static func directoryArgs(revision: String, path: String = "") -> [String] {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty {
            return ["ls-tree", revision]
        }
        return ["ls-tree", revision, trimmed + "/"]
    }

    /// Arguments for listing all blob paths at a revision (used lazily when searching/filtering).
    public static func allFilePathsArgs(revision: String) -> [String] {
        ["ls-tree", "-r", "--name-only", revision]
    }

    /// Canonical sort order shared by eager and lazy tree loading: folders first, then numeric name order.
    public static func sortNodes(_ nodes: [RevisionTreeNode]) -> [RevisionTreeNode] {
        nodes.sorted { l, r in
            if (l.kind == .tree) != (r.kind == .tree) { return l.kind == .tree }
            return NumericSort.compare(l.name, r.name) < 0
        }
    }

    /// Parses single-directory `git ls-tree <rev> [<path>/]` output (`<mode> <type> <sha>\t<path>`).
    /// Folder nodes have `children == nil` until expanded on demand.
    public static func parseDirectory(_ output: String) -> [RevisionTreeNode] {
        var nodes: [RevisionTreeNode] = []
        for line in output.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let meta = line[..<tab].split(separator: " ")
            guard meta.count >= 2, let kind = RevisionTreeNode.Kind(rawValue: String(meta[1])) else { continue }
            let path = String(line[line.index(after: tab)...])
            nodes.append(RevisionTreeNode(path: path, kind: kind, children: nil))
        }
        return sortNodes(nodes)
    }

    /// Lists direct children of `path` (`""` for root) at `revision`.
    public static func directory(revision: String, path: String = "", in repo: URL) async throws -> [RevisionTreeNode] {
        let out = try await Git.run(directoryArgs(revision: revision, path: path), in: repo)
        return parseDirectory(out)
    }

    /// Returns all ancestor directory paths for a file path, shallowest first (e.g. `"a/b/c.swift"` -> `["a", "a/b"]`).
    public static func ancestorDirectories(of path: String) -> [String] {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return [] }
        let parts = trimmed.split(separator: "/")
        guard parts.count > 1 else { return [] }
        var result: [String] = []
        result.reserveCapacity(parts.count - 1)
        var current = ""
        for part in parts.dropLast() {
            current = current.isEmpty ? String(part) : "\(current)/\(part)"
            result.append(current)
        }
        return result
    }

    /// Lists all file paths at `revision` for lazy search/filtering.
    public static func allFilePaths(revision: String, in repo: URL) async throws -> [String] {
        let out = try await Git.run(allFilePathsArgs(revision: revision), in: repo)
        return out.split(separator: "\n").map(String.init)
    }

    /// Filters a cached list of file paths by case-insensitive substring match, prioritizing filename hits.
    public static func filterPaths(_ paths: [String], query: String, limit: Int = 500) -> [RevisionTreeNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        var nameMatches: [String] = []
        var pathMatches: [String] = []
        for path in paths {
            let nameStart = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
            if path[nameStart...].localizedCaseInsensitiveContains(trimmed) {
                nameMatches.append(path)
            } else if path.localizedCaseInsensitiveContains(trimmed) {
                pathMatches.append(path)
            }
        }
        nameMatches.sort { NumericSort.compare($0, $1) < 0 }
        if nameMatches.count >= limit {
            return nameMatches.prefix(limit).map { RevisionTreeNode(path: $0, kind: .blob, children: nil) }
        }
        pathMatches.sort { NumericSort.compare($0, $1) < 0 }
        let remaining = limit - nameMatches.count
        var combined: [RevisionTreeNode] = []
        combined.reserveCapacity(min(limit, nameMatches.count + pathMatches.count))
        for p in nameMatches { combined.append(RevisionTreeNode(path: p, kind: .blob, children: nil)) }
        for p in pathMatches.prefix(remaining) { combined.append(RevisionTreeNode(path: p, kind: .blob, children: nil)) }
        return combined
    }

    /// Parses full `ls-tree -r -t` (`<mode> <type> <sha>\t<path>`) into a tree, folders first then by name.
    /// Uses depth bucketing so building large trees is linear in entry count rather than O(n log n * pathLen).
    public static func parseTree(_ output: String) -> [RevisionTreeNode] {
        var entriesByDepth: [[(path: String, kind: RevisionTreeNode.Kind)]] = []
        for line in output.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let meta = line[..<tab].split(separator: " ")
            guard meta.count >= 2, let kind = RevisionTreeNode.Kind(rawValue: String(meta[1])) else { continue }
            let pathSlice = line[line.index(after: tab)...]
            var depth = 0
            for b in pathSlice.utf8 where b == UInt8(ascii: "/") { depth += 1 }
            while entriesByDepth.count <= depth { entriesByDepth.append([]) }
            entriesByDepth[depth].append((String(pathSlice), kind))
        }
        guard !entriesByDepth.isEmpty else { return [] }

        var childrenOf: [String: [RevisionTreeNode]] = [:]
        // Build bottom-up so each folder's sorted children are ready before the folder node is constructed.
        for depth in stride(from: entriesByDepth.count - 1, through: 0, by: -1) {
            for (path, kind) in entriesByDepth[depth] {
                let children: [RevisionTreeNode]? = kind == .tree ? sortNodes(childrenOf.removeValue(forKey: path) ?? []) : nil
                let node = RevisionTreeNode(path: path, kind: kind, children: children)
                let parent: String
                if let slash = path.lastIndex(of: "/") {
                    parent = String(path[..<slash])
                } else {
                    parent = ""
                }
                childrenOf[parent, default: []].append(node)
            }
        }
        return sortNodes(childrenOf[""] ?? [])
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

    /// Lines as an editor numbers them: a final newline ends the last line instead of starting another.
    public static func lineCount(of text: String) -> Int {
        guard let last = text.utf8.last else { return 0 }
        let newline = UInt8(ascii: "\n")
        return text.utf8.reduce(last == newline ? 0 : 1) { $1 == newline ? $0 + 1 : $0 }
    }

    /// Git's own heuristic: a NUL byte in the first 8000 bytes means binary.
    public static func isBinary(_ data: Data) -> Bool {
        data.prefix(8000).contains(0)
    }
}
