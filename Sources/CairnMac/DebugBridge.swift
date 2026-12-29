import AppKit
import Darwin
import Foundation
import GitCore
import os
import SwiftUI

/// Opt-in Unix domain socket debug bridge for automated E2E testing.
///
/// Dormant unless `CAIRN_DEBUG_SOCKET` or `CAIRN_DEBUG_BRIDGE=1` is set in the environment.
@MainActor
enum DebugBridge {
    private static var server: DebugBridgeSocketServer?
    private static weak var launcher: LauncherModel?
    private static var openSettingsAction: OpenSettingsAction?

    static func startIfRequested(launcher: LauncherModel, openSettings: OpenSettingsAction) {
        self.launcher = launcher
        self.openSettingsAction = openSettings
        guard server == nil else { return }
        guard let socketPath = DebugBridgeConfig.socketPath() else { return }

        let bridgeServer = DebugBridgeSocketServer(socketPath: socketPath) { rawRequest in
            await Self.handleRawRequest(rawRequest)
        }
        do {
            try bridgeServer.start()
            server = bridgeServer
            log("listening on \(socketPath)")
        } catch {
            log("failed to start on \(socketPath): \(error)")
        }
    }

    static func stop() {
        server?.stop()
        server = nil
    }

    private static func log(_ message: String) {
        let line = "[DebugBridge] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }

    private static func handleRawRequest(_ data: Data) async -> (Data, shouldQuit: Bool) {
        let command: DebugBridgeCommand
        do {
            command = try DebugBridgeCodec.decodeRequest(data)
        } catch {
            let resp = DebugBridgeResponse.failure(error.localizedDescription, state: launcher.map(captureState))
            let encoded = (try? DebugBridgeCodec.encodeResponse(resp)) ?? Data(#"{"ok":false,"error":"encode error"}"#.utf8)
            return (encoded, false)
        }

        let (response, shouldQuit) = await dispatch(command)
        let encoded = (try? DebugBridgeCodec.encodeResponse(response))
            ?? Data(#"{"ok":false,"error":"failed to encode response"}"#.utf8)
        return (encoded, shouldQuit)
    }

    private static func dispatch(_ command: DebugBridgeCommand) async -> (DebugBridgeResponse, Bool) {
        guard let launcher else {
            return (.failure("LauncherModel is not attached."), false)
        }

        switch command {
        case .ping:
            return (.success(message: "pong", state: captureState(launcher)), false)

        case .state:
            return (.success(state: captureState(launcher)), false)

        case .openRepo(let path, let urlString):
            if let urlString {
                guard let url = URL(string: urlString) else {
                    return (.failure("Invalid URL: \(urlString)", state: captureState(launcher)), false)
                }
                await launcher.openIncomingURL(url)
                await launcher.active.reload()
                return (.success(state: captureState(launcher)), false)
            }
            if let path {
                let resolved = CairnURL.resolveLocalPath(path)
                guard FileManager.default.fileExists(atPath: resolved.path) else {
                    return (.failure("Path does not exist: \(resolved.path)", state: captureState(launcher)), false)
                }
                let folder = CairnURL.resolveFolder(for: resolved)
                await launcher.openOrInit(folder)
                await launcher.active.reload()
                TestRun.bringForward(launcher.mainWindow)
                launcher.updateMainWindowKeyState()
                return (.success(state: captureState(launcher)), false)
            }
            return (.failure("open_repo requires path or url", state: captureState(launcher)), false)

        case .closeTab(let index):
            if let index {
                guard launcher.pages.indices.contains(index) else {
                    return (.failure("Tab index \(index) out of range (0..<\(launcher.pages.count)).", state: captureState(launcher)), false)
                }
                launcher.close(at: index)
            } else {
                launcher.closeActive()
            }
            return (.success(state: captureState(launcher)), false)

        case .switchTab(let index, let direction):
            if let index {
                guard launcher.pages.indices.contains(index) else {
                    return (.failure("Tab index \(index) out of range (0..<\(launcher.pages.count)).", state: captureState(launcher)), false)
                }
                launcher.select(index)
            } else if let direction {
                switch direction {
                case .next: launcher.selectNext()
                case .previous: launcher.selectPrevious()
                }
            }
            if launcher.active.url != nil && launcher.active.commits.isEmpty {
                await launcher.active.reload()
            }
            return (.success(state: captureState(launcher)), false)

        case .switchPage(let page):
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            switch page {
            case .history:
                repo.showPage(.allBranches)
            case .changes:
                repo.showPage(.localChanges)
                await repo.loadLocalChanges()
            case .stashes:
                repo.showPage(.stashes)
            }
            return (.success(state: captureState(launcher)), false)

        case .stageAll:
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            await repo.stageAll()
            if let err = repo.localChangesError {
                return (.failure(err, state: captureState(launcher)), false)
            }
            return (.success(state: captureState(launcher)), false)

        case .unstageAll:
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            await repo.unstageAll()
            if let err = repo.localChangesError {
                return (.failure(err, state: captureState(launcher)), false)
            }
            return (.success(state: captureState(launcher)), false)

        case .commit(let message, let autoStage):
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            if !autoStage && repo.staged.isEmpty {
                return (.failure("No staged changes to commit.", state: captureState(launcher)), false)
            }
            repo.commitMessage = message
            await repo.performCommit(stageAllFirst: autoStage)
            if let err = repo.localChangesError ?? repo.commitValidationError {
                return (.failure(err, state: captureState(launcher)), false)
            }
            return (.success(state: captureState(launcher)), false)

        case .selectCommit(let sha):
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            guard repo.commits.contains(where: { $0.id.hasPrefix(sha) }) else {
                return (.failure("Commit '\(sha)' not found in loaded history.", state: captureState(launcher)), false)
            }
            repo.selectCommit(sha: sha)
            await repo.loadFiles()
            return (.success(state: captureState(launcher)), false)

        case .searchCommits(let query, let mode, let close):
            let repo = launcher.active
            guard repo.url != nil else {
                return (.failure("No active repository open.", state: captureState(launcher)), false)
            }
            if close {
                repo.closeCommitSearch()
                return (.success(state: captureState(launcher)), false)
            }
            repo.openCommitSearch()
            if let mode {
                repo.searchMode = mode
            }
            repo.searchQuery = query ?? ""
            await repo.runCommitSearch()
            return (.success(state: captureState(launcher)), false)

        case .openSheet(let sheet):
            return await openSheet(sheet, launcher: launcher)

        case .closeSheet:
            launcher.sheet = nil
            launcher.active.activeSheet = nil
            // Let SwiftUI dismiss the sheet cleanly so its modal menu-disabling state resets.
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                launcher.updateMainWindowKeyState()
                if launcher.mainWindow?.attachedSheet == nil && launcher.isMainWindowKey {
                    break
                }
            }
            return (.success(state: captureState(launcher)), false)

        case .invokeMenu(let menu, let title, let key, let modifiers):
            return await invokeMenu(
                menuTitle: menu,
                itemTitle: title,
                keyEquivalent: key,
                modifiers: modifiers,
                launcher: launcher
            )

        case .openSettings:
            guard let openSettingsAction else {
                return (.failure("openSettings action is unavailable.", state: captureState(launcher)), false)
            }
            TestRun.bringForward()
            openSettingsAction()
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                if let settings = findSettingsWindow(launcher: launcher) {
                    settings.makeKeyAndOrderFront(nil)
                    launcher.updateMainWindowKeyState()
                    if isSettingsWindowKey(launcher: launcher) {
                        // Allow one SwiftUI tick so `.commands` disabled states flush for the new key window.
                        try? await Task.sleep(for: .milliseconds(100))
                        break
                    }
                }
            }
            launcher.updateMainWindowKeyState()
            return (.success(state: captureState(launcher)), false)

        case .closeSettings:
            if let settings = findSettingsWindow(launcher: launcher) {
                settings.performClose(nil)
                try? await Task.sleep(for: .milliseconds(100))
            }
            TestRun.bringForward(launcher.mainWindow)
            try? await Task.sleep(for: .milliseconds(50))
            launcher.updateMainWindowKeyState()
            return (.success(state: captureState(launcher)), false)

        case .bench(let action, let count):
            return (await bench(action, count: count, launcher: launcher), false)

        case .quit:
            return (.success(message: "quitting", state: captureState(launcher)), true)
        }
    }

    private static func openSheet(_ sheet: DebugBridgeSheet, launcher: LauncherModel) async -> (DebugBridgeResponse, Bool) {
        let repo = launcher.active
        // Clear any existing sheet first so SwiftUI transitions cleanly.
        launcher.sheet = nil
        repo.activeSheet = nil

        switch sheet {
        case .commandPalette:
            launcher.sheet = .palette()
        case .workspaces:
            launcher.sheet = .workspaces
        case .newTab:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            launcher.sheet = .newTab
        case .clone:
            launcher.sheet = .clone()
        case .reflog:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestReflog()
        case .statistics:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestStatistics()
            return (.success(state: captureState(launcher)), false) // A sidebar page since S-110, not a sheet.
        case .cleanup:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestCleanup()
        case .createBranch:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestNewBranch()
        case .repositorySettings:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            launcher.requestRepositorySettings()
            return (.success(state: captureState(launcher)), false) // A page of the Settings window, not a sheet.
        case .commandLog:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestCommandLog()
        case .fetch:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestFetch()
        case .pull:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestPull()
        case .push:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestPush()
        case .addRemote:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestAddRemote()
        case .stash:
            guard repo.url != nil else { return (.failure("No active repository open.", state: captureState(launcher)), false) }
            repo.requestStash()
        }

        // Wait briefly for AppKit to attach the sheet so an immediate close_sheet doesn't race presentation.
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(40))
            if launcher.mainWindow?.attachedSheet != nil { break }
        }
        let state = captureState(launcher)
        if state.activeSheet == nil {
            return (.failure("Sheet '\(sheet.rawValue)' could not be opened (preconditions not met).", state: state), false)
        }
        return (.success(state: state), false)
    }

    private static func invokeMenu(
        menuTitle: String?,
        itemTitle: String?,
        keyEquivalent: String?,
        modifiers: [DebugBridgeModifier],
        launcher: LauncherModel
    ) async -> (DebugBridgeResponse, Bool) {
        guard let mainMenu = NSApp.mainMenu else {
            return (.failure("NSApp.mainMenu is unavailable.", state: captureState(launcher)), false)
        }

        // Ensure the app is active so SwiftUI/AppKit menu validation reflects the current key window.
        if !NSApp.isActive || NSApp.keyWindow == nil {
            TestRun.bringForward(NSApp.keyWindow == nil ? launcher.mainWindow : nil)
            try? await Task.sleep(for: .milliseconds(60))
        }
        launcher.updateMainWindowKeyState()

        let wantedMods = modifierFlags(from: modifiers)
        guard let match = findMenuItem(
            in: mainMenu,
            breadcrumb: [],
            menuFilter: menuTitle,
            itemTitle: itemTitle,
            keyEquivalent: keyEquivalent?.lowercased(),
            modifiers: keyEquivalent != nil ? wantedMods : nil
        ) else {
            let desc = itemTitle ?? keyEquivalent ?? "(unknown)"
            return (.failure("Menu item '\(desc)' not found in NSApp.mainMenu.", state: captureState(launcher)), false)
        }

        NSApp.mainMenu?.update()
        match.parentMenu.delegate?.menuNeedsUpdate?(match.parentMenu)
        match.parentMenu.delegate?.menuWillOpen?(match.parentMenu)
        match.parentMenu.update()
        var item = match.parentMenu.items[match.index]
        if !item.isEnabled && launcher.isMainWindowKey {
            // SwiftUI updates NSMenuItem.isEnabled asynchronously after sheet/window transitions.
            MenuCommandBridge.shared.refresh()
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(60))
                launcher.mainWindow?.makeKeyAndOrderFront(nil)
                launcher.updateMainWindowKeyState()
                NSApp.mainMenu?.update()
                match.parentMenu.delegate?.menuNeedsUpdate?(match.parentMenu)
                match.parentMenu.delegate?.menuWillOpen?(match.parentMenu)
                match.parentMenu.update()
                if match.index < match.parentMenu.items.count {
                    item = match.parentMenu.items[match.index]
                }
                if item.isEnabled { break }
            }
        }
        let wasEnabled = item.isEnabled
        guard wasEnabled else {
            match.parentMenu.delegate?.menuDidClose?(match.parentMenu)
            let result = DebugBridgeMenuResult(
                matchedTitle: item.title,
                menuPath: match.path,
                wasEnabled: false,
                invoked: false
            )
            return (.success(message: "Menu item is disabled.", state: captureState(launcher), menuResult: result), false)
        }

        match.parentMenu.performActionForItem(at: match.index)
        match.parentMenu.delegate?.menuDidClose?(match.parentMenu)
        try? await Task.sleep(for: .milliseconds(120))
        launcher.updateMainWindowKeyState()

        let result = DebugBridgeMenuResult(
            matchedTitle: item.title,
            menuPath: match.path,
            wasEnabled: wasEnabled,
            invoked: true
        )
        return (.success(state: captureState(launcher), menuResult: result), false)
    }

    private struct MenuMatch {
        let parentMenu: NSMenu
        let index: Int
        let path: String
    }

    private static func findMenuItem(
        in menu: NSMenu,
        breadcrumb: [String],
        menuFilter: String?,
        itemTitle: String?,
        keyEquivalent: String?,
        modifiers: NSEvent.ModifierFlags?
    ) -> MenuMatch? {
        menu.update()
        let inMatchingMenu: Bool = {
            guard let menuFilter else { return true }
            return breadcrumb.contains { normalizeMenuTitle($0) == normalizeMenuTitle(menuFilter) }
        }()

        for (idx, item) in menu.items.enumerated() {
            if let submenu = item.submenu {
                let nextCrumb = breadcrumb + [item.title]
                if let nested = findMenuItem(
                    in: submenu,
                    breadcrumb: nextCrumb,
                    menuFilter: menuFilter,
                    itemTitle: itemTitle,
                    keyEquivalent: keyEquivalent,
                    modifiers: modifiers
                ) {
                    return nested
                }
                continue
            }

            guard inMatchingMenu, !item.isSeparatorItem else { continue }

            var matched = true
            if let itemTitle {
                matched = matched && (normalizeMenuTitle(item.title) == normalizeMenuTitle(itemTitle))
            }
            if let keyEquivalent, let modifiers {
                let itemMods = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
                matched = matched && (item.keyEquivalent.lowercased() == keyEquivalent && itemMods == modifiers)
            }
            if matched {
                let path = (breadcrumb + [item.title]).joined(separator: " > ")
                return MenuMatch(parentMenu: menu, index: idx, path: path)
            }
        }
        return nil
    }

    private static func normalizeMenuTitle(_ title: String) -> String {
        title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .lowercased()
    }

    private static func modifierFlags(from modifiers: [DebugBridgeModifier]) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for mod in modifiers {
            switch mod {
            case .command: flags.insert(.command)
            case .shift: flags.insert(.shift)
            case .option: flags.insert(.option)
            case .control: flags.insert(.control)
            }
        }
        return flags
    }

    private static func findSettingsWindow(launcher: LauncherModel) -> NSWindow? {
        NSApp.windows.first { window in
            window !== launcher.mainWindow
                && !window.isSheet
                && window.isVisible
                && (window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
                    || window.title.localizedCaseInsensitiveContains("settings"))
        }
    }

    private static func isSettingsWindowKey(launcher: LauncherModel) -> Bool {
        guard let key = NSApp.keyWindow else { return false }
        guard key !== launcher.mainWindow, !key.isSheet else { return false }
        return key.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
            || key.title.localizedCaseInsensitiveContains("settings")
    }

    private static func captureState(_ launcher: LauncherModel) -> DebugBridgeAppState {
        launcher.updateMainWindowKeyState()
        let active = launcher.active
        let tabs = launcher.pages.enumerated().map { index, page in
            DebugBridgeTabState(
                index: index,
                path: page.url?.path,
                name: page.url?.lastPathComponent ?? "New Tab",
                isActive: index == launcher.activeIndex
            )
        }

        let activePage: String = {
            guard active.url != nil else { return "welcome" }
            switch active.page {
            case .localChanges: return "changes"
            case .stashes: return "stashes"
            case .statistics: return "statistics"
            case .pullRequest: return "pullRequest"
            default: return "history"
            }
        }()

        let activeSheet: String? = {
            if let sheet = launcher.sheet {
                switch sheet {
                case .palette: return "commandPalette"
                case .workspaces: return "workspaces"
                case .newTab: return "newTab"
                case .clone: return "clone"
                case .initRepo: return "initRepo"
                case .trustRepo: return "trustRepo"
                }
            }
            if let repoSheet = active.activeSheet {
                return String(repoSheet.id.split(separator: ":", maxSplits: 1).first ?? Substring(repoSheet.id))
            }
            return nil
        }()

        return DebugBridgeAppState(
            tabs: tabs,
            activeTabIndex: launcher.activeIndex,
            activeRepoPath: active.url?.path,
            activePage: activePage,
            activeSheet: activeSheet,
            workspaceName: launcher.activeWorkspace.name,
            selectedCommitSHA: active.selectedCommit,
            commitCount: active.commits.count,
            stagedCount: active.staged.count,
            unstagedCount: active.unstaged.count,
            branchCount: active.branches.count,
            isSettingsWindowKey: isSettingsWindowKey(launcher: launcher),
            isMainWindowKey: launcher.isMainWindowKey,
            isSearchingCommits: active.isSearchingCommits,
            searchQuery: active.searchQuery,
            searchResultCount: active.searchResults.count,
            lastError: active.error ?? active.localChangesError ?? active.commitValidationError
        )
    }

    static func terminateCleanly() {
        stop()
        for window in NSApp.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
        }
        NSApp.terminate(nil)
    }
}

/// Non-isolated POSIX Unix domain socket server with Swift 6 strict concurrency safety.
private final class DebugBridgeSocketServer: Sendable {
    enum ServerError: Error, CustomStringConvertible {
        case pathTooLong(String)
        case syscallFailed(String, Int32)

        var description: String {
            switch self {
            case .pathTooLong(let path):
                "Unix socket path exceeds \(DebugBridgeConfig.maxSocketPathBytes) bytes: \(path)"
            case .syscallFailed(let name, let code):
                "\(name) failed: \(String(cString: strerror(code))) (errno \(code))"
            }
        }
    }

    private struct State: Sendable {
        var listenFD: Int32 = -1
        var stopped: Bool = false
    }

    private let socketPath: String
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let acceptQueue = DispatchQueue(label: "it.thomasporro.cairn.debug-bridge.accept", qos: .userInitiated)
    private let handler: @Sendable (Data) async -> (Data, shouldQuit: Bool)

    init(socketPath: String, handler: @escaping @Sendable (Data) async -> (Data, shouldQuit: Bool)) {
        self.socketPath = socketPath
        self.handler = handler
    }

    func start() throws {
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count <= DebugBridgeConfig.maxSocketPathBytes else {
            throw ServerError.pathTooLong(socketPath)
        }

        // Remove any stale socket file from a prior crashed test run.
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ServerError.syscallFailed("socket", errno)
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: pathBytes.count + 1) { dst in
                for (i, byte) in pathBytes.enumerated() {
                    dst[i] = byte
                }
                dst[pathBytes.count] = 0
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw ServerError.syscallFailed("bind", err)
        }

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            unlink(socketPath)
            throw ServerError.syscallFailed("listen", err)
        }

        state.withLock {
            $0.listenFD = fd
            $0.stopped = false
        }

        acceptQueue.async { [self] in
            self.acceptLoop(listenFD: fd)
        }
    }

    func stop() {
        let fdToClose: Int32 = state.withLock {
            $0.stopped = true
            let fd = $0.listenFD
            $0.listenFD = -1
            return fd
        }
        if fdToClose >= 0 {
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
        unlink(socketPath)
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            let isStopped = state.withLock { $0.stopped }
            if isStopped { break }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let requestData = Self.readRequest(fd: clientFD)
            let handler = self.handler
            Task {
                let (responseData, shouldQuit) = await handler(requestData)
                var payload = responseData
                payload.append(0x0A) // newline delimiter
                Self.writeAll(fd: clientFD, data: payload)
                Darwin.close(clientFD)
                if shouldQuit {
                    await MainActor.run {
                        DebugBridge.terminateCleanly()
                    }
                }
            }
        }
    }

    private static func readRequest(fd: Int32) -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let maxBytes = 1_048_576
        while buffer.count < maxBytes {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(chunk, count: n)
                if let newlineIndex = buffer.firstIndex(of: 0x0A) {
                    return Data(buffer[..<newlineIndex])
                }
            } else {
                break
            }
        }
        return buffer
    }

    private static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalSent = 0
            while totalSent < rawBuffer.count {
                let written = Darwin.write(fd, base.advanced(by: totalSent), rawBuffer.count - totalSent)
                if written <= 0 {
                    if errno == EINTR { continue }
                    break
                }
                totalSent += written
            }
        }
    }
}
