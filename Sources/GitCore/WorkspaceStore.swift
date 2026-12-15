import Foundation

/// A named set of repository tabs with an accent color (mirrors C# `ViewModels/Workspace.cs`).
public struct Workspace: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// Theme identifier from `Theme.all` (e.g. `"system"`, `"blue"`, `"mint"`).
    public var color: String
    public var repos: [String]
    public var activeRepo: String?

    public init(
        id: UUID = UUID(),
        name: String,
        color: String = "system",
        repos: [String] = [],
        activeRepo: String? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.repos = repos
        self.activeRepo = activeRepo
    }
}

/// Persisted list of workspaces and the currently active workspace ID.
public struct WorkspaceState: Codable, Equatable, Sendable {
    public var workspaces: [Workspace]
    public var activeWorkspaceID: UUID

    public init(workspaces: [Workspace] = [], activeWorkspaceID: UUID? = nil) {
        if workspaces.isEmpty {
            let fallback = Workspace(name: "Default", color: "system")
            self.workspaces = [fallback]
            self.activeWorkspaceID = fallback.id
        } else {
            self.workspaces = workspaces
            if let activeWorkspaceID, workspaces.contains(where: { $0.id == activeWorkspaceID }) {
                self.activeWorkspaceID = activeWorkspaceID
            } else {
                self.activeWorkspaceID = workspaces[0].id
            }
        }
    }

    public var activeWorkspace: Workspace {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces[0]
    }
}

/// JSON persistence for workspaces, respecting `APP_STORE` isolation for tests and snapshots.
public struct WorkspaceStore: Sendable {
    public let fileURL: URL

    public static var defaultFileURL: URL {
        if let override = ProcessInfo.processInfo.environment["APP_STORE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
                .deletingLastPathComponent()
                .appendingPathComponent("SourceGit-test-workspaces.json")
        }
        return RecentRepositoryStore.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("workspaces.json")
    }

    public init(fileURL: URL = WorkspaceStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public func load() -> WorkspaceState {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(WorkspaceState.self, from: data) else {
            return WorkspaceState()
        }
        return WorkspaceState(workspaces: decoded.workspaces, activeWorkspaceID: decoded.activeWorkspaceID)
    }

    public func save(_ state: WorkspaceState) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: fileURL, options: .atomic)
    }
}
