import Foundation

/// A named set of repository tabs with an accent color (mirrors C# `ViewModels/Workspace.cs`).
public struct Workspace: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// Theme identifier from `Theme.all` (e.g. `"system"`, `"blue"`, `"mint"`).
    public var color: String
    public var repos: [String]
    public var activeRepo: String?
    /// Whether this workspace restores its saved tabs on startup (mirrors C# `Workspace.RestoreOnStartup`).
    public var restoreOnStartup: Bool
    /// Optional per-workspace default clone directory (mirrors C# `Workspace.DefaultCloneDir`).
    public var defaultCloneDir: String

    public init(
        id: UUID = UUID(),
        name: String,
        color: String = "system",
        repos: [String] = [],
        activeRepo: String? = nil,
        restoreOnStartup: Bool = true,
        defaultCloneDir: String = ""
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.repos = repos
        self.activeRepo = activeRepo
        self.restoreOnStartup = restoreOnStartup
        self.defaultCloneDir = defaultCloneDir
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, color, repos, activeRepo, restoreOnStartup, defaultCloneDir
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.color = try container.decodeIfPresent(String.self, forKey: .color) ?? "system"
        self.repos = try container.decodeIfPresent([String].self, forKey: .repos) ?? []
        self.activeRepo = try container.decodeIfPresent(String.self, forKey: .activeRepo)
        self.restoreOnStartup = try container.decodeIfPresent(Bool.self, forKey: .restoreOnStartup) ?? true
        self.defaultCloneDir = try container.decodeIfPresent(String.self, forKey: .defaultCloneDir) ?? ""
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
            self.workspaces = workspaces.map { ws in
                var normalized = ws
                if let active = normalized.activeRepo, !normalized.repos.contains(active) {
                    normalized.activeRepo = normalized.repos.first
                }
                return normalized
            }
            if let activeWorkspaceID, self.workspaces.contains(where: { $0.id == activeWorkspaceID }) {
                self.activeWorkspaceID = activeWorkspaceID
            } else {
                self.activeWorkspaceID = self.workspaces[0].id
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
                .appendingPathComponent("Cairn-test-workspaces.json")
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
