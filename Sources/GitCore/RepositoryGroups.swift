import Foundation

/// A row on the welcome page: a group folder or a repository (C# `ViewModels/RepositoryNode.cs`).
public enum WelcomeNode: Identifiable, Hashable, Sendable {
    case group(path: String, children: [WelcomeNode])
    case repository(RepositoryEntry)

    public var id: String {
        switch self {
        case .group(let path, _): "group:\(path)"
        case .repository(let entry): entry.path
        }
    }

    public var name: String {
        switch self {
        case .group(let path, _): String(path.split(separator: "/").last ?? "")
        case .repository(let entry): entry.name
        }
    }

    /// nil for repositories so `List(children:)` shows no disclosure triangle.
    public var children: [WelcomeNode]? {
        if case .group(_, let children) = self { return children }
        return nil
    }
}

/// Pure operations on the welcome list's entries and group paths, so they can be tested and saved as-is.
public enum RepositoryGroups {
    /// Groups first, then repositories, each sorted by name.
    public static func tree(entries: [RepositoryEntry], groups: [String]) -> [WelcomeNode] {
        var all = Set(groups.filter { !$0.isEmpty })
        for group in entries.compactMap(\.group) where !group.isEmpty { all.insert(group) }
        for path in all { // every parent of a nested group exists too
            var parts = path.split(separator: "/").map(String.init)
            while parts.count > 1 { parts.removeLast(); all.insert(parts.joined(separator: "/")) }
        }
        func level(_ parent: String?) -> [WelcomeNode] {
            let childGroups = all.filter { parentPath(of: $0) == parent }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { WelcomeNode.group(path: $0, children: level($0)) }
            let repos = entries.filter { ($0.group ?? "").isEmpty ? parent == nil : $0.group == parent }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map(WelcomeNode.repository)
            return childGroups + repos
        }
        return level(nil)
    }

    /// The most recently opened entries, newest first. Entries never opened in Cairn are left out.
    public static func recent(_ entries: [RepositoryEntry], limit: Int = 5) -> [RepositoryEntry] {
        Array(entries.filter { $0.lastOpened != nil }
            .sorted { $0.lastOpened! > $1.lastOpened! }
            .prefix(limit))
    }

    public static func parentPath(of group: String) -> String? {
        guard let slash = group.lastIndex(of: "/") else { return nil }
        return String(group[..<slash])
    }

    public static func move(_ path: String, toGroup group: String?, in entries: inout [RepositoryEntry]) {
        guard let i = entries.firstIndex(where: { $0.path == path }) else { return }
        entries[i].group = (group?.isEmpty ?? true) ? nil : group
    }

    public static func renameGroup(_ old: String, to new: String, entries: inout [RepositoryEntry], groups: inout [String]) {
        func renamed(_ path: String) -> String {
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        }
        groups = groups.map(renamed)
        for i in entries.indices { entries[i].group = entries[i].group.map(renamed) }
    }

    /// Removes the group, its subgroups, and their entries from the list (folders on disk stay).
    public static func deleteGroup(_ path: String, entries: inout [RepositoryEntry], groups: inout [String]) {
        let inside = { (g: String?) in g == path || (g?.hasPrefix(path + "/") ?? false) }
        groups.removeAll(where: inside)
        entries.removeAll { inside($0.group) }
    }
}

/// Finds repositories under a folder (C# `ViewModels/ScanRepositories.cs`: up to 5 levels deep,
/// skips hidden folders, does not look inside a repository).
public enum RepositoryScanner {
    public static func scan(_ root: URL, maxDepth: Int = 5) -> [URL] {
        var found: [URL] = []
        func walk(_ dir: URL, depth: Int) {
            let subdirs = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for sub in subdirs.sorted(by: { $0.path < $1.path })
            where (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if FileManager.default.fileExists(atPath: sub.appendingPathComponent(".git").path) {
                    found.append(sub.standardizedFileURL)
                } else if depth < maxDepth {
                    walk(sub, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        return found
    }
}
