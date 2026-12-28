import Foundation

/// App-wide settings saved as JSON (C# `ViewModels/Preferences.cs`, `preference.json`).
/// Every field has a default and decodes leniently so adding a setting never drops the file.
public struct AppPreferences: Codable, Equatable, Sendable {
    /// What happens by itself for the repository on screen.
    public enum BackgroundFetch: String, Codable, Sendable { case off, check, fetch }
    public enum Theme: String, Codable, CaseIterable, Sendable { case system, light, dark }

    public var theme: Theme = .system
    /// App icon colour identifier (`forest-jade` uses the compiled native `.icon`).
    public var appIcon = "forest-jade"
    /// Empty means the system monospaced font.
    public var monospaceFontFamily = ""
    public var editorFontSize: Double = 13
    public var defaultCloneDir = FileManager.default.homeDirectoryForCurrentUser.path
    /// Empty means git's own `merge.guitool`.
    public var mergeToolCommand = ""
    /// App names passed to `open -a` (C# `Models/ShellOrTerminal.cs`, `ExternalTool.cs`).
    public var terminal = "Terminal"
    public var editor = ""
    public var imageDiffMode = ""
    /// C# `UseFullTextDiff`.
    public var showsAllDiffLines = false
    /// Keeps the checked-out local branch visible in place when its parent folder is collapsed.
    public var keepCurrentBranchVisibleInCollapsedFolders = true
    /// Combines a local branch and its matching remote branches on the same commit into one badge.
    public var useCompactBranchNamesInGraph = true
    /// Looks authors up at Gravatar, Libravatar and the hosting service; off shows initials and asks nobody.
    public var showsAvatars = true
    /// C# `EnableAutoFetch` and `AutoFetchInterval`, which know only `off` and `fetch`.
    public var backgroundFetch: BackgroundFetch = .check
    public var backgroundFetchMinutes = 10
    /// View > Zoom In / Zoom Out: scale of text and layout, one of `zoomSteps`.
    public var uiZoom: Double = 1
    /// Recover Lost Work: save a copy before an action that can lose work, kept `recoveryDays` days.
    public var recoveryEnabled = true
    public var recoveryDays = 7
    /// The address the Clone sheet takes for a repository picked from an account.
    public var clonesWithSSH = false

    public static let backgroundFetchIntervals = [5, 10, 15, 30, 60]

    public static let terminals = ["Terminal", "iTerm", "Warp", "Ghostty", "kitty", "Alacritty", "WezTerm"]
    public static let editors = ["Visual Studio Code", "Cursor", "Zed", "Sublime Text", "Nova", "BBEdit", "Xcode"]

    /// Pane and window minimums do not grow, so 150 % still fits a 1470-point laptop screen.
    public static let zoomSteps: [Double] = [0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5]

    /// The next step up or down from `zoom`, or nil at the end of `zoomSteps`.
    public static func zoomStep(from zoom: Double, up: Bool) -> Double? {
        up ? zoomSteps.first { $0 > zoom + 0.001 } : zoomSteps.last { $0 < zoom - 0.001 }
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppPreferences()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        theme = v(.theme, d.theme)
        appIcon = v(.appIcon, d.appIcon)
        monospaceFontFamily = v(.monospaceFontFamily, d.monospaceFontFamily)
        editorFontSize = v(.editorFontSize, d.editorFontSize)
        defaultCloneDir = v(.defaultCloneDir, d.defaultCloneDir)
        mergeToolCommand = v(.mergeToolCommand, d.mergeToolCommand)
        terminal = v(.terminal, d.terminal)
        editor = v(.editor, d.editor)
        imageDiffMode = v(.imageDiffMode, d.imageDiffMode)
        showsAllDiffLines = v(.showsAllDiffLines, d.showsAllDiffLines)
        keepCurrentBranchVisibleInCollapsedFolders = v(.keepCurrentBranchVisibleInCollapsedFolders, d.keepCurrentBranchVisibleInCollapsedFolders)
        useCompactBranchNamesInGraph = v(.useCompactBranchNamesInGraph, d.useCompactBranchNamesInGraph)
        showsAvatars = v(.showsAvatars, d.showsAvatars)
        backgroundFetch = v(.backgroundFetch, d.backgroundFetch)
        let minutes = v(.backgroundFetchMinutes, d.backgroundFetchMinutes)
        backgroundFetchMinutes = Self.backgroundFetchIntervals.contains(minutes) ? minutes : d.backgroundFetchMinutes
        let zoom = v(.uiZoom, d.uiZoom)
        uiZoom = Self.zoomSteps.contains(zoom) ? zoom : d.uiZoom
        recoveryEnabled = v(.recoveryEnabled, d.recoveryEnabled)
        clonesWithSSH = v(.clonesWithSSH, d.clonesWithSSH)
        let days = v(.recoveryDays, d.recoveryDays)
        recoveryDays = RecoveryStore.retentionChoices.contains(days) ? days : d.recoveryDays
    }
}

public struct PreferencesStore: Sendable {
    public let fileURL: URL

    public static var defaultFileURL: URL {
        RecentRepositoryStore.defaultFileURL.deletingLastPathComponent().appendingPathComponent("preferences.json")
    }

    public init(fileURL: URL = PreferencesStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    public func load() -> AppPreferences {
        loadJSONFile(AppPreferences.self, from: fileURL) ?? AppPreferences()
    }

    public func save(_ preferences: AppPreferences) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(preferences).write(to: fileURL, options: .atomic)
    }
}

/// `git config` reads and writes. `globalFile` sets `GIT_CONFIG_GLOBAL`, so tests and snapshot
/// mode never touch the user's real `~/.gitconfig`.
public enum GitConfig {
    public enum Scope: String, Sendable { case global, local }

    public static func getArgs(_ key: String, scope: Scope) -> [String] { ["config", "--\(scope.rawValue)", "--get", key] }

    /// Empty `value` unsets the key, like the C# Preferences page.
    public static func setArgs(_ key: String, _ value: String, scope: Scope) -> [String] {
        value.isEmpty ? ["config", "--\(scope.rawValue)", "--unset", key] : ["config", "--\(scope.rawValue)", key, value]
    }

    /// Reads a boolean the way git does: `yes`, `on` and numbers other than 0 are true too.
    public static func bool(_ value: String) -> Bool {
        ["true", "yes", "on"].contains(value.lowercased()) || (Int(value) ?? 0) != 0
    }

    /// Returns "" when the key is unset.
    public static func get(_ key: String, scope: Scope = .global, in dir: URL = FileManager.default.homeDirectoryForCurrentUser,
                           globalFile: URL? = nil) async -> String {
        let out = try? await Git.runCapture(getArgs(key, scope: scope), in: dir, extraEnv: env(globalFile))
        guard let out, out.exitCode == 0 else { return "" }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func set(_ key: String, _ value: String, scope: Scope = .global, in dir: URL = FileManager.default.homeDirectoryForCurrentUser,
                           globalFile: URL? = nil) async throws {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let out = try await Git.runCapture(setArgs(key, value, scope: scope), in: dir, extraEnv: env(globalFile))
        // Exit 5 = unsetting a key that is not set.
        guard out.exitCode == 0 || (value.isEmpty && out.exitCode == 5) else {
            throw GitError(message: out.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// What `key` is without this repository's own value: system and global config, and the files they include.
    public static func inheritedBool(_ key: String, in repo: URL, globalFile: URL? = nil) async -> Bool {
        let args = ["config", "--show-scope", "--type=bool", "--get-all", key]
        let out = try? await Git.runCapture(args, in: repo, extraEnv: env(globalFile))
        let inherited = out?.stdout.gitLines().last { !$0.hasPrefix("local\t") && !$0.hasPrefix("worktree\t") }
        return inherited?.hasSuffix("\ttrue") ?? false
    }

    private static func env(_ globalFile: URL?) -> [String: String] {
        globalFile.map { ["GIT_CONFIG_GLOBAL": $0.path] } ?? [:]
    }
}
