import Foundation

/// Open repository tabs, saved so they come back after a restart (C# `Preferences.Workspace.Repositories`).
/// A `nil` path is a "New Tab" showing the welcome page.
public struct TabSession: Codable, Equatable, Sendable {
    public var paths: [String?]
    public var activeIndex: Int

    public init(paths: [String?] = [nil], activeIndex: Int = 0) {
        self.paths = paths.isEmpty ? [nil] : paths
        self.activeIndex = min(max(activeIndex, 0), self.paths.count - 1)
    }
}

public struct TabSessionStore: Sendable {
    public let fileURL: URL

    public static var defaultFileURL: URL {
        RecentRepositoryStore.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("open-tabs.json")
    }

    public init(fileURL: URL = TabSessionStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public func load() -> TabSession {
        guard let data = try? Data(contentsOf: fileURL),
              let session = try? JSONDecoder().decode(TabSession.self, from: data) else {
            return TabSession()
        }
        // Re-run init clamping so a hand-edited file can't crash the launcher.
        return TabSession(paths: session.paths, activeIndex: session.activeIndex)
    }

    public func save(_ session: TabSession) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(session).write(to: fileURL, options: .atomic)
    }
}
