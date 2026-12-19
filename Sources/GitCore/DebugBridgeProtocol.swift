import Foundation

/// Environment variable configuration for the opt-in in-app debug bridge.
///
/// The debug bridge is completely dormant during normal user launches. It only
/// activates when `CAIRN_DEBUG_SOCKET` is set to a non-empty path, or when
/// `CAIRN_DEBUG_BRIDGE=1` (using `defaultSocketPath`).
public enum DebugBridgeConfig: Sendable {
    public static let socketEnvKey = "CAIRN_DEBUG_SOCKET"
    public static let enabledEnvKey = "CAIRN_DEBUG_BRIDGE"
    public static let defaultSocketPath = "/tmp/cairn-debug.sock"
    /// Maximum Unix domain socket path length on Darwin (`sizeof(sockaddr_un.sun_path) - 1`).
    public static let maxSocketPathBytes = 103

    /// Returns the socket path to listen on, or `nil` when the debug bridge is disabled.
    public static func socketPath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let explicit = environment[socketEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        if let flag = environment[enabledEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           flag == "1" || flag == "true" || flag == "yes" {
            return defaultSocketPath
        }
        return nil
    }
}

/// Page identifiers exposed over the debug bridge.
public enum DebugBridgePage: String, Codable, Equatable, Sendable, CaseIterable {
    case history
    case changes
    case stashes
}

/// Sheet identifiers supported by `open_sheet` and reported in `activeSheet`.
public enum DebugBridgeSheet: String, Codable, Equatable, Sendable, CaseIterable {
    case commandPalette
    case workspaces
    case clone
    case reflog
    case statistics
    case cleanup
    case createBranch
    case repositorySettings
    case commandLog
    case fetch
    case pull
    case push
    case addRemote
    case stash
    case newTab
}

/// Tab switch direction when `switch_tab` is called without an explicit index.
public enum DebugBridgeTabDirection: String, Codable, Equatable, Sendable {
    case next
    case previous
}

/// Modifier key names accepted by `invoke_menu`.
public enum DebugBridgeModifier: String, Codable, Equatable, Sendable, CaseIterable {
    case command
    case shift
    case option
    case control
}

/// Typed request commands accepted by the in-app debug bridge.
public enum DebugBridgeCommand: Equatable, Sendable {
    case ping
    case state
    case openRepo(path: String?, url: String?)
    case closeTab(index: Int?)
    case switchTab(index: Int?, direction: DebugBridgeTabDirection?)
    case switchPage(DebugBridgePage)
    case stageAll
    case unstageAll
    case commit(message: String, autoStage: Bool)
    case selectCommit(sha: String)
    case searchCommits(query: String?, mode: CommitSearchMode?, close: Bool)
    case openSheet(DebugBridgeSheet)
    case closeSheet
    case invokeMenu(menu: String?, title: String?, key: String?, modifiers: [DebugBridgeModifier])
    case openSettings
    case closeSettings
    /// Timing probes for `tools/bench-ui.sh`: `action` is reset, report, settle, step_commits or scroll_history.
    case bench(action: String, count: Int?)
    case quit
}

/// Errors produced when decoding or validating a debug bridge request.
public enum DebugBridgeProtocolError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON(String)
    case unknownCommand(String)
    case missingParameter(command: String, parameter: String)
    case invalidParameter(command: String, parameter: String, value: String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            "Invalid JSON request: \(detail)"
        case .unknownCommand(let cmd):
            "Unknown command: \(cmd)"
        case .missingParameter(let cmd, let param):
            "Command '\(cmd)' requires parameter '\(param)'."
        case .invalidParameter(let cmd, let param, let value):
            "Invalid value '\(value)' for parameter '\(param)' in command '\(cmd)'."
        }
    }
}

/// Snapshot of a single open repository tab.
public struct DebugBridgeTabState: Codable, Equatable, Sendable {
    public let index: Int
    public let path: String?
    public let name: String
    public let isActive: Bool

    public init(index: Int, path: String?, name: String, isActive: Bool) {
        self.index = index
        self.path = path
        self.name = name
        self.isActive = isActive
    }
}

/// Live application state returned by `ping`, `state`, and mutating commands.
public struct DebugBridgeAppState: Codable, Equatable, Sendable {
    public let tabs: [DebugBridgeTabState]
    public let activeTabIndex: Int
    public let activeRepoPath: String?
    public let activePage: String
    public let activeSheet: String?
    public let workspaceName: String
    public let selectedCommitSHA: String?
    public let commitCount: Int
    public let stagedCount: Int
    public let unstagedCount: Int
    public let branchCount: Int
    public let isSettingsWindowKey: Bool
    public let isMainWindowKey: Bool
    public let isSearchingCommits: Bool
    public let searchQuery: String
    public let searchResultCount: Int
    public let lastError: String?

    public init(
        tabs: [DebugBridgeTabState],
        activeTabIndex: Int,
        activeRepoPath: String?,
        activePage: String,
        activeSheet: String?,
        workspaceName: String,
        selectedCommitSHA: String?,
        commitCount: Int,
        stagedCount: Int,
        unstagedCount: Int,
        branchCount: Int,
        isSettingsWindowKey: Bool,
        isMainWindowKey: Bool,
        isSearchingCommits: Bool = false,
        searchQuery: String = "",
        searchResultCount: Int = 0,
        lastError: String? = nil
    ) {
        self.tabs = tabs
        self.activeTabIndex = activeTabIndex
        self.activeRepoPath = activeRepoPath
        self.activePage = activePage
        self.activeSheet = activeSheet
        self.workspaceName = workspaceName
        self.selectedCommitSHA = selectedCommitSHA
        self.commitCount = commitCount
        self.stagedCount = stagedCount
        self.unstagedCount = unstagedCount
        self.branchCount = branchCount
        self.isSettingsWindowKey = isSettingsWindowKey
        self.isMainWindowKey = isMainWindowKey
        self.isSearchingCommits = isSearchingCommits
        self.searchQuery = searchQuery
        self.searchResultCount = searchResultCount
        self.lastError = lastError
    }
}

/// Diagnostic payload returned by `invoke_menu`.
public struct DebugBridgeMenuResult: Codable, Equatable, Sendable {
    public let matchedTitle: String?
    public let menuPath: String?
    public let wasEnabled: Bool
    public let invoked: Bool

    public init(matchedTitle: String?, menuPath: String?, wasEnabled: Bool, invoked: Bool) {
        self.matchedTitle = matchedTitle
        self.menuPath = menuPath
        self.wasEnabled = wasEnabled
        self.invoked = invoked
    }
}

/// JSON response envelope sent back over the debug bridge socket.
public struct DebugBridgeResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let message: String?
    public let error: String?
    public let state: DebugBridgeAppState?
    public let menuResult: DebugBridgeMenuResult?

    public init(
        ok: Bool,
        message: String? = nil,
        error: String? = nil,
        state: DebugBridgeAppState? = nil,
        menuResult: DebugBridgeMenuResult? = nil
    ) {
        self.ok = ok
        self.message = message
        self.error = error
        self.state = state
        self.menuResult = menuResult
    }

    public static func success(
        message: String? = nil,
        state: DebugBridgeAppState? = nil,
        menuResult: DebugBridgeMenuResult? = nil
    ) -> DebugBridgeResponse {
        DebugBridgeResponse(ok: true, message: message, error: nil, state: state, menuResult: menuResult)
    }

    public static func failure(_ error: String, state: DebugBridgeAppState? = nil) -> DebugBridgeResponse {
        DebugBridgeResponse(ok: false, message: nil, error: error, state: state, menuResult: nil)
    }
}

/// Wire representation for requests (flat JSON object with `"cmd"` + named fields).
private struct WireRequest: Codable {
    var cmd: String
    var path: String?
    var url: String?
    var index: Int?
    var direction: String?
    var page: String?
    var message: String?
    var autoStage: Bool?
    var sha: String?
    var query: String?
    var mode: String?
    var close: Bool?
    var sheet: String?
    var menu: String?
    var title: String?
    var key: String?
    var modifiers: [String]?
}

/// Stateless JSON encoder/decoder for debug bridge requests and responses.
public enum DebugBridgeCodec: Sendable {
    public static func decodeRequest(_ data: Data) throws -> DebugBridgeCommand {
        let wire: WireRequest
        do {
            wire = try JSONDecoder().decode(WireRequest.self, from: data)
        } catch {
            throw DebugBridgeProtocolError.invalidJSON(error.localizedDescription)
        }

        let cmd = wire.cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        switch cmd {
        case "ping":
            return .ping
        case "state":
            return .state
        case "open_repo":
            let path = nonEmpty(wire.path)
            let url = nonEmpty(wire.url)
            guard path != nil || url != nil else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "path or url")
            }
            return .openRepo(path: path, url: url)
        case "close_tab":
            return .closeTab(index: wire.index)
        case "switch_tab":
            if let index = wire.index {
                return .switchTab(index: index, direction: nil)
            }
            if let dirRaw = nonEmpty(wire.direction) {
                guard let dir = DebugBridgeTabDirection(rawValue: dirRaw.lowercased()) else {
                    throw DebugBridgeProtocolError.invalidParameter(command: cmd, parameter: "direction", value: dirRaw)
                }
                return .switchTab(index: nil, direction: dir)
            }
            throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "index or direction")
        case "switch_page":
            guard let pageRaw = nonEmpty(wire.page) else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "page")
            }
            guard let page = DebugBridgePage(rawValue: pageRaw.lowercased()) else {
                throw DebugBridgeProtocolError.invalidParameter(command: cmd, parameter: "page", value: pageRaw)
            }
            return .switchPage(page)
        case "stage_all":
            return .stageAll
        case "unstage_all":
            return .unstageAll
        case "commit":
            guard let message = nonEmpty(wire.message) else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "message")
            }
            return .commit(message: message, autoStage: wire.autoStage ?? false)
        case "select_commit":
            guard let sha = nonEmpty(wire.sha) else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "sha")
            }
            return .selectCommit(sha: sha)
        case "search_commits":
            let close = wire.close ?? false
            let query = nonEmpty(wire.query)
            if !close && query == nil {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "query")
            }
            var parsedMode: CommitSearchMode?
            if let modeRaw = nonEmpty(wire.mode) {
                guard let mode = parseSearchMode(modeRaw) else {
                    throw DebugBridgeProtocolError.invalidParameter(command: cmd, parameter: "mode", value: modeRaw)
                }
                parsedMode = mode
            }
            return .searchCommits(query: query, mode: parsedMode, close: close)
        case "open_sheet":
            guard let sheetRaw = nonEmpty(wire.sheet) else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "sheet")
            }
            guard let sheet = DebugBridgeSheet(rawValue: sheetRaw) else {
                throw DebugBridgeProtocolError.invalidParameter(command: cmd, parameter: "sheet", value: sheetRaw)
            }
            return .openSheet(sheet)
        case "close_sheet":
            return .closeSheet
        case "invoke_menu":
            let title = nonEmpty(wire.title)
            let key = nonEmpty(wire.key)
            guard title != nil || key != nil else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "title or key")
            }
            var parsedModifiers: [DebugBridgeModifier] = []
            for raw in wire.modifiers ?? [] {
                guard let mod = DebugBridgeModifier(rawValue: raw.lowercased()) else {
                    throw DebugBridgeProtocolError.invalidParameter(command: cmd, parameter: "modifiers", value: raw)
                }
                parsedModifiers.append(mod)
            }
            return .invokeMenu(menu: nonEmpty(wire.menu), title: title, key: key, modifiers: parsedModifiers)
        case "open_settings":
            return .openSettings
        case "close_settings":
            return .closeSettings
        case "bench":
            guard let action = nonEmpty(wire.mode) else {
                throw DebugBridgeProtocolError.missingParameter(command: cmd, parameter: "mode")
            }
            return .bench(action: action, count: wire.index)
        case "quit":
            return .quit
        default:
            throw DebugBridgeProtocolError.unknownCommand(cmd)
        }
    }

    public static func encodeRequest(_ command: DebugBridgeCommand) throws -> Data {
        var wire = WireRequest(cmd: "")
        switch command {
        case .ping:
            wire.cmd = "ping"
        case .state:
            wire.cmd = "state"
        case .openRepo(let path, let url):
            wire.cmd = "open_repo"
            wire.path = path
            wire.url = url
        case .closeTab(let index):
            wire.cmd = "close_tab"
            wire.index = index
        case .switchTab(let index, let direction):
            wire.cmd = "switch_tab"
            wire.index = index
            wire.direction = direction?.rawValue
        case .switchPage(let page):
            wire.cmd = "switch_page"
            wire.page = page.rawValue
        case .stageAll:
            wire.cmd = "stage_all"
        case .unstageAll:
            wire.cmd = "unstage_all"
        case .commit(let message, let autoStage):
            wire.cmd = "commit"
            wire.message = message
            if autoStage { wire.autoStage = true }
        case .selectCommit(let sha):
            wire.cmd = "select_commit"
            wire.sha = sha
        case .searchCommits(let query, let mode, let close):
            wire.cmd = "search_commits"
            wire.query = query
            wire.mode = mode?.rawValue.lowercased()
            if close { wire.close = true }
        case .openSheet(let sheet):
            wire.cmd = "open_sheet"
            wire.sheet = sheet.rawValue
        case .closeSheet:
            wire.cmd = "close_sheet"
        case .invokeMenu(let menu, let title, let key, let modifiers):
            wire.cmd = "invoke_menu"
            wire.menu = menu
            wire.title = title
            wire.key = key
            if !modifiers.isEmpty {
                wire.modifiers = modifiers.map(\.rawValue)
            }
        case .openSettings:
            wire.cmd = "open_settings"
        case .closeSettings:
            wire.cmd = "close_settings"
        case .bench(let action, let count):
            wire.cmd = "bench"
            wire.mode = action
            wire.index = count
        case .quit:
            wire.cmd = "quit"
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(wire)
    }

    public static func encodeResponse(_ response: DebugBridgeResponse) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(response)
    }

    public static func decodeResponse(_ data: Data) throws -> DebugBridgeResponse {
        try JSONDecoder().decode(DebugBridgeResponse.self, from: data)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseSearchMode(_ raw: String) -> CommitSearchMode? {
        switch raw.lowercased() {
        case "message": .message
        case "author": .author
        case "sha", "commit": .sha
        case "path", "file": .path
        case "content": .content
        default: nil
        }
    }
}
