import Foundation
import Testing
@testable import GitCore

@Test func debugBridgeConfigIsOptInOnly() {
    #expect(DebugBridgeConfig.socketPath(environment: [:]) == nil)
    #expect(DebugBridgeConfig.socketPath(environment: ["CAIRN_DEBUG_BRIDGE": "0"]) == nil)
    #expect(DebugBridgeConfig.socketPath(environment: ["CAIRN_DEBUG_BRIDGE": "false"]) == nil)
    #expect(DebugBridgeConfig.socketPath(environment: ["CAIRN_DEBUG_SOCKET": "   "]) == nil)

    #expect(
        DebugBridgeConfig.socketPath(environment: ["CAIRN_DEBUG_BRIDGE": "1"])
            == DebugBridgeConfig.defaultSocketPath
    )
    #expect(
        DebugBridgeConfig.socketPath(environment: ["CAIRN_DEBUG_BRIDGE": "true"])
            == DebugBridgeConfig.defaultSocketPath
    )
    #expect(
        DebugBridgeConfig.socketPath(environment: [
            "CAIRN_DEBUG_BRIDGE": "1",
            "CAIRN_DEBUG_SOCKET": "/tmp/custom-cairn.sock",
        ]) == "/tmp/custom-cairn.sock"
    )
}

@Test func debugBridgeCommandRoundTripsAllVariants() throws {
    let commands: [DebugBridgeCommand] = [
        .ping,
        .state,
        .openRepo(path: "/tmp/repo-a", url: nil),
        .openRepo(path: nil, url: "cairn://open?path=%2Ftmp%2Frepo-b"),
        .closeTab(index: nil),
        .closeTab(index: 1),
        .switchTab(index: 0, direction: nil),
        .switchTab(index: nil, direction: .next),
        .switchTab(index: nil, direction: .previous),
        .switchPage(.history),
        .switchPage(.changes),
        .switchPage(.stashes),
        .stageAll,
        .unstageAll,
        .commit(message: "feat: add bridge", autoStage: false),
        .commit(message: "fix: auto stage", autoStage: true),
        .selectCommit(sha: "abcdef1"),
        .searchCommits(query: "initial", mode: .message, close: false),
        .searchCommits(query: "alice", mode: .author, close: false),
        .searchCommits(query: nil, mode: nil, close: true),
        .openSheet(.commandPalette),
        .openSheet(.reflog),
        .bench(action: "scroll_history", count: 300),
        .bench(action: "report", count: nil),
        .openSheet(.workspaces),
        .openSheet(.statistics),
        .openSheet(.cleanup),
        .openSheet(.createBranch),
        .closeSheet,
        .invokeMenu(menu: "View", title: "Local Changes", key: nil, modifiers: []),
        .invokeMenu(menu: nil, title: nil, key: "2", modifiers: [.command]),
        .invokeMenu(menu: "Repository", title: "Reflog…", key: nil, modifiers: [.command, .shift]),
        .openSettings,
        .closeSettings,
        .quit,
    ]

    for command in commands {
        let encoded = try DebugBridgeCodec.encodeRequest(command)
        let decoded = try DebugBridgeCodec.decodeRequest(encoded)
        #expect(decoded == command)
    }
}

@Test func debugBridgeRejectsInvalidRequests() {
    let cases: [(String, DebugBridgeProtocolError)] = [
        (#"{"cmd":"unknown_action"}"#, .unknownCommand("unknown_action")),
        (#"{"cmd":"open_repo"}"#, .missingParameter(command: "open_repo", parameter: "path or url")),
        (#"{"cmd":"switch_tab"}"#, .missingParameter(command: "switch_tab", parameter: "index or direction")),
        (#"{"cmd":"switch_tab","direction":"sideways"}"#, .invalidParameter(command: "switch_tab", parameter: "direction", value: "sideways")),
        (#"{"cmd":"switch_page"}"#, .missingParameter(command: "switch_page", parameter: "page")),
        (#"{"cmd":"switch_page","page":"unknown"}"#, .invalidParameter(command: "switch_page", parameter: "page", value: "unknown")),
        (#"{"cmd":"commit","message":"   "}"#, .missingParameter(command: "commit", parameter: "message")),
        (#"{"cmd":"select_commit"}"#, .missingParameter(command: "select_commit", parameter: "sha")),
        (#"{"cmd":"search_commits"}"#, .missingParameter(command: "search_commits", parameter: "query")),
        (#"{"cmd":"search_commits","query":"hi","mode":"bogus"}"#, .invalidParameter(command: "search_commits", parameter: "mode", value: "bogus")),
        (#"{"cmd":"open_sheet"}"#, .missingParameter(command: "open_sheet", parameter: "sheet")),
        (#"{"cmd":"open_sheet","sheet":"notASheet"}"#, .invalidParameter(command: "open_sheet", parameter: "sheet", value: "notASheet")),
        (#"{"cmd":"invoke_menu"}"#, .missingParameter(command: "invoke_menu", parameter: "title or key")),
        (#"{"cmd":"invoke_menu","key":"k","modifiers":["super"]}"#, .invalidParameter(command: "invoke_menu", parameter: "modifiers", value: "super")),
    ]

    for (json, expectedError) in cases {
        let data = Data(json.utf8)
        #expect(throws: expectedError) {
            try DebugBridgeCodec.decodeRequest(data)
        }
    }

    #expect(throws: DebugBridgeProtocolError.self) {
        try DebugBridgeCodec.decodeRequest(Data("not valid json".utf8))
    }
}

@Test func debugBridgeResponseRoundTripsFullState() throws {
    let state = DebugBridgeAppState(
        tabs: [
            DebugBridgeTabState(index: 0, path: "/tmp/repo-a", name: "repo-a", isActive: false),
            DebugBridgeTabState(index: 1, path: "/tmp/repo-b", name: "repo-b", isActive: true),
        ],
        activeTabIndex: 1,
        activeRepoPath: "/tmp/repo-b",
        activePage: "changes",
        activeSheet: "reflog",
        workspaceName: "Default",
        selectedCommitSHA: "0123456789abcdef",
        commitCount: 4,
        stagedCount: 1,
        unstagedCount: 2,
        branchCount: 3,
        isSettingsWindowKey: false,
        isMainWindowKey: true,
        isSearchingCommits: true,
        searchQuery: "init",
        searchResultCount: 1,
        lastError: nil
    )
    let menuResult = DebugBridgeMenuResult(
        matchedTitle: "Local Changes",
        menuPath: "View > Local Changes",
        wasEnabled: true,
        invoked: true
    )
    let response = DebugBridgeResponse.success(message: "pong", state: state, menuResult: menuResult)

    let encoded = try DebugBridgeCodec.encodeResponse(response)
    let decoded = try DebugBridgeCodec.decodeResponse(encoded)
    #expect(decoded == response)

    let failure = DebugBridgeResponse.failure("Repo not open", state: state)
    let failureDecoded = try DebugBridgeCodec.decodeResponse(try DebugBridgeCodec.encodeResponse(failure))
    #expect(failureDecoded == failure)
}
