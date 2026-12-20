import Foundation

public struct RepositoryEntry: Identifiable, Hashable, Codable, Sendable {
    public let path: String
    public var name: String
    /// Welcome-page group path like `Work/Clients`; nil is the top level. Optional so older files still decode.
    public var group: String?
    /// Set each time the repository is opened; nil for entries saved before this field existed.
    public var lastOpened: Date?

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, name: String? = nil) {
        let normalized = Self.normalize(path)
        self.path = normalized
        if let name, !name.isEmpty {
            self.name = name
        } else {
            let last = URL(fileURLWithPath: normalized).lastPathComponent
            self.name = last.isEmpty ? normalized : last
        }
    }

    public var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public static func normalize(_ raw: String) -> String {
        var normalized = raw.replacingOccurrences(of: "\\", with: "/")
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }
}

public struct RecentRepositoryStore: Sendable {
    public let fileURL: URL

    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Cairn", isDirectory: true)
            .appendingPathComponent("recent-repositories.json")
    }

    public init(fileURL: URL = RecentRepositoryStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    /// Loads saved repositories without removing entries whose paths no longer exist.
    public func load() -> [RepositoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([RepositoryEntry].self, from: data)) ?? []
    }

    public func save(_ entries: [RepositoryEntry]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func recordOpen(_ url: URL) throws -> [RepositoryEntry] {
        var entries = load()
        let path = RepositoryEntry(path: url.standardizedFileURL.path).path
        // Keep the user's name and group when a known repository is reopened.
        var entry = entries.first { $0.path == path } ?? RepositoryEntry(path: path)
        entry.lastOpened = Date()
        entries.removeAll { $0.path == path }
        entries.insert(entry, at: 0)
        try save(entries)
        return entries
    }

    private var groupsFileURL: URL {
        fileURL.deletingPathExtension().appendingPathExtension("groups.json")
    }

    /// Group paths, including empty groups that no entry references yet.
    public func loadGroups() -> [String] {
        guard let data = try? Data(contentsOf: groupsFileURL) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    public func saveGroups(_ groups: [String]) throws {
        try FileManager.default.createDirectory(at: groupsFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(groups.sorted()).write(to: groupsFileURL, options: .atomic)
    }

    @discardableResult
    public func remove(path: String) throws -> [RepositoryEntry] {
        let normalized = RepositoryEntry.normalize(path)
        var entries = load()
        entries.removeAll { $0.path == normalized }
        try save(entries)
        return entries
    }
}
