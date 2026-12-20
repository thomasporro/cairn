import AppKit
import Foundation
import GitCore
import Observation
import SwiftUI

enum LauncherSheet: Identifiable {
    /// `step` opens straight on a second list (snapshots only).
    case palette(step: PaletteStep? = nil)
    case workspaces
    /// ⌘T / + over an open repository: pick one to open in a new tab.
    case newTab
    /// `start` begins cloning right away (snapshot mode shows live output).
    case clone(url: String = "", start: Bool = false)
    /// The folder is not inside a repository; offer `git init` (C# `ViewModels/Init.cs`).
    case initRepo(URL, reason: String)
    /// Git refused the repository due to dubious ownership; offer `safe.directory` (C# `ViewModels/TrustRepository.cs`).
    case trustRepo(URL, safeDirectory: String, reason: String)
    var id: String {
        switch self {
        case .palette: "palette"
        case .workspaces: "workspaces"
        case .newTab: "newTab"
        case .clone: "clone"
        case .initRepo(let url, _): "init:\(url.path)"
        case .trustRepo(let url, _, _): "trust:\(url.path)"
        }
    }
}

/// Bridges `@Observable` launcher/repo changes into `CairnMacApp.body` so SwiftUI
/// rebuilds `.commands` enabled states when the active repo or key window changes.
@MainActor
final class MenuCommandBridge: ObservableObject {
    static let shared = MenuCommandBridge()
    @Published private(set) var revision = 0

    func refresh() {
        revision &+= 1
    }
}

/// App-level state: the open repository tabs of the main window (C# `ViewModels/Launcher.cs`).
/// Each tab is its own `RepoModel`; a tab with `url == nil` shows the welcome page.
@MainActor @Observable
final class LauncherModel {
    private(set) var pages: [RepoModel]
    private(set) var activeIndex: Int
    private let sessionStore: TabSessionStore
    private let workspaceStore: WorkspaceStore
    @ObservationIgnored private let persistenceQueue = DispatchQueue(label: "it.thomasporro.cairn.launcher-persistence", qos: .utility)
    @ObservationIgnored private var deferredMenuRefreshTask: Task<Void, Never>?
    private(set) var workspaces: [Workspace]
    private(set) var activeWorkspaceID: UUID
    /// App-level sheet over the main window (works on the welcome page too).
    var sheet: LauncherSheet?
    /// Drives the folder picker for Open Repository… from menus, toolbar, or welcome page.
    var isImportingRepository = false
    /// The Settings window: its page, and where it is inside Repositories.
    private(set) var settingsTab: SettingsTab = .appearance
    var settingsPath: [SettingsRoute] = []
    let settingsSearch = SettingsSearch()
    /// Opens the Settings window. Set by ContentView, where the SwiftUI action is available.
    @ObservationIgnored var openSettingsWindow: () -> Void = {}
    /// SwiftUI's openWindow, set by `LauncherView`.
    @ObservationIgnored var openWindowWithID: (String) -> Void = { _ in }
    @ObservationIgnored private var isWatchingWindows = false
    /// Set by the palette; runs once the palette sheet is gone so follow-up sheets can present.
    var pendingPaletteAction: (@MainActor () -> Void)?
    /// The window showing the active page (main, or welcome with no repository open), registered by `RepoTabBarAccessory`.
    weak var mainWindow: NSWindow? {
        didSet { updateMainWindowKeyState() }
    }
    /// True while the main repository window (not Settings or a sheet) is key.
    private(set) var isMainWindowKey = false
    /// Bumped when ⌘F is pressed on the Welcome page so its repository filter takes focus.
    var focusWelcomeFilterToken = 0

    var active: RepoModel { pages[activeIndex] }

    var activeWorkspace: Workspace {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces[0]
    }

    var activeWorkspaceTint: Color? {
        let colorID = activeWorkspace.color
        guard colorID != "system" else { return nil }
        return Theme.all.first { $0.id == colorID }?.tint
    }

    func accentColor(for workspace: Workspace) -> Color {
        if let theme = Theme.all.first(where: { $0.id == workspace.color }), theme.id != "system" {
            return theme.accent
        }
        return Palette.accent
    }

    func updateMainWindowKeyState() {
        let nextKey: Bool
        if let mainWindow {
            nextKey = NSApp.keyWindow === mainWindow
                || (NSApp.keyWindow == nil && mainWindow.isVisible && mainWindow.attachedSheet == nil)
        } else {
            nextKey = false
        }
        if isMainWindowKey != nextKey {
            isMainWindowKey = nextKey
            MenuCommandBridge.shared.refresh()
        }
    }

    /// Active repository model for menu commands, or `nil` when Settings or another window is key.
    var activeRepoForMenuCommand: RepoModel? {
        if let key = NSApp.keyWindow {
            if let mainWindow {
                guard key === mainWindow else { return nil }
            } else {
                guard !key.isSheet,
                      key.identifier?.rawValue.localizedCaseInsensitiveContains("settings") != true else {
                    return nil
                }
            }
            return active
        }
        if let mainWindow, mainWindow.isVisible, mainWindow.attachedSheet == nil {
            return active
        }
        return nil
    }

    func showSettings(_ tab: SettingsTab, path: [SettingsRoute] = []) {
        settingsPath = path
        settingsTab = tab
    }

    func requestSettings(_ tab: SettingsTab) {
        settingsSearch.clear()
        showSettings(tab)
        openSettingsWindow()
    }

    /// Repository Settings… goes straight to the repository, without the list.
    func requestRepositorySettings() {
        guard active.activeSheet == nil, let url = active.url else { return }
        settingsSearch.clear()
        settingsTab = .repositories
        settingsPath = [.repository(RepositorySettingsModel(url: url, launcher: self))]
        openSettingsWindow()
    }

    func requestOpenRepository() {
        isImportingRepository = true
    }

    func requestClone() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        sheet = .clone()
    }

    func requestCommandPalette() {
        if case .palette = sheet {
            sheet = nil
            return
        }
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        sheet = .palette()
    }

    /// Routes ⌘F / toolbar Search to the active view's search or filter bar.
    func requestFind() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        if repo.url == nil {
            focusWelcomeFilterToken += 1
        } else {
            repo.requestFind()
        }
    }

    func requestConfigureWorkspaces() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        sheet = .workspaces
    }

    init(
        sessionStore: TabSessionStore? = nil,
        workspaceStore: WorkspaceStore? = nil,
        restore: Bool = true
    ) {
        let store = sessionStore ?? Self.defaultSessionStore()
        let wsStore = workspaceStore ?? WorkspaceStore()
        self.sessionStore = store
        self.workspaceStore = wsStore

        let isSnapshot = ProcessInfo.processInfo.environment["APP_SNAPSHOT"] != nil
        let wsState = restore && !isSnapshot ? wsStore.load() : WorkspaceState()
        self.workspaces = wsState.workspaces
        self.activeWorkspaceID = wsState.activeWorkspaceID

        // Snapshot runs start from one clean tab so captures are deterministic.
        let session = restore && !isSnapshot ? store.load() : TabSession()
        var restored: [RepoModel] = []
        for path in session.paths {
            let page = RepoModel()
            if let path, RepositoryEntry(path: path).exists {
                page.openRepository(URL(fileURLWithPath: path))
            }
            restored.append(page)
        }
        pages = restored
        activeIndex = session.activeIndex
        pages.forEach { attach($0) }

        if restore && !isSnapshot && restored.count > 1 {
            let inactivePages = restored.enumerated().compactMap { idx, page in
                idx != session.activeIndex && page.url != nil ? page : nil
            }
            if !inactivePages.isEmpty {
                Task(priority: .utility) {
                    try? await Task.sleep(for: .milliseconds(350))
                    for page in inactivePages {
                        await page.loadIfNeeded()
                    }
                }
            }
        }
    }

    /// Lets a page open another repository (a submodule) as a tab.
    @discardableResult
    private func attach(_ page: RepoModel) -> RepoModel {
        page.openInTab = { [weak self] url in self?.open(url) }
        return page
    }

    private static func defaultSessionStore() -> TabSessionStore {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return TabSessionStore(fileURL: URL(fileURLWithPath: path).deletingLastPathComponent()
                .appendingPathComponent("Cairn-test-open-tabs.json"))
        }
        return TabSessionStore()
    }

    /// Opens `url` in the active tab when it shows the welcome page, switches to an existing tab
    /// for the same repository, or adds a new tab.
    func open(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let existing = pages.firstIndex(where: { $0.url?.path == path }) {
            activeIndex = existing
        } else if active.url == nil {
            active.openRepository(url)
        } else {
            let page = attach(RepoModel())
            page.openRepository(url)
            pages.insert(page, at: activeIndex + 1)
            activeIndex += 1
        }
        save()
    }

    /// Opens a folder the user picked: its repository root, a trust prompt on dubious ownership,
    /// or the init sheet when it is not a repository.
    func openOrInit(_ url: URL) async {
        switch await InitCommand.repositoryRoot(of: url) {
        case .success(let root):
            open(root)
        case .failure(let error):
            if SafeDirectoryCommand.isDubiousOwnership(error.message) {
                let safeDir = SafeDirectoryCommand.suggestedDirectory(for: url.path, from: error.message)
                let reason = SafeDirectoryCommand.firstErrorLine(error.message)
                sheet = .trustRepo(url, safeDirectory: safeDir, reason: reason)
            } else {
                sheet = .initRepo(url, reason: error.message)
            }
        }
    }

    /// Handles an incoming `cairn://` deep link or local file/folder URL, opening or focusing its tab.
    func openIncomingURL(_ url: URL) async {
        let localURL: URL
        if let action = CairnURL.parse(url) {
            switch action {
            case .open(let path):
                localURL = CairnURL.resolveLocalPath(path)
            }
        } else if url.isFileURL {
            localURL = url.standardizedFileURL
        } else {
            return
        }

        guard FileManager.default.fileExists(atPath: localURL.path) else { return }
        let folder = CairnURL.resolveFolder(for: localURL)
        await openOrInit(folder)
        TestRun.bringForward(mainWindow)
    }

    /// With no repository open the welcome window shows, the main window otherwise. The welcome
    /// window is created without minimize, resize or full screen, so a tiling window manager such
    /// as AeroSpace floats it as it does Xcode's (it decides when a window appears). The other
    /// window is only hidden, and each change reads the current state, so a repository opening and
    /// closing in quick succession cannot leave both hidden.
    func watchWindows() {
        guard !isWatchingWindows else { return }
        isWatchingWindows = true
        showWindowForActivePage()
        observeActivePage()
    }

    private func observeActivePage() {
        withObservationTracking { _ = active.url } onChange: { [weak self] in
            Task { @MainActor in
                self?.showWindowForActivePage()
                self?.observeActivePage()
            }
        }
    }

    private func showWindowForActivePage() {
        let wanted = active.url == nil ? "welcome" : "main"
        func window(_ id: String) -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == id } }
        if let shown = window(wanted) {
            if !shown.isVisible {
                mainWindow = shown
                TestRun.bringForward(shown)
            }
        } else {
            openWindowWithID(wanted)
        }
        if let other = window(wanted == "main" ? "welcome" : "main"), other.isVisible { other.orderOut(nil) }
    }

    /// ⌘T and +: the New Tab sheet over a repository; on the welcome page, focus its filter instead.
    func requestNewTab() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil, sheet == nil else { return }
        if repo.url == nil {
            focusWelcomeFilterToken += 1
        } else {
            sheet = .newTab
        }
    }

    func newTab() {
        pages.insert(attach(RepoModel()), at: activeIndex + 1)
        activeIndex += 1
        save()
    }

    /// Closing the last tab leaves one welcome tab, as C# `Launcher.CloseTab` does.
    func close(at index: Int) {
        guard pages.indices.contains(index) else { return }
        pages[index].closeRepository()
        if pages.count == 1 {
            pages = [attach(RepoModel())]
            activeIndex = 0
        } else {
            pages.remove(at: index)
            if index < activeIndex || activeIndex == pages.count {
                activeIndex -= 1
            }
        }
        save()
    }

    func closeActive() { close(at: activeIndex) }

    /// Closes every tab except the one at `index`.
    func closeOthers(keeping index: Int) {
        guard pages.indices.contains(index), pages.count > 1 else { return }
        let kept = pages[index]
        for (i, page) in pages.enumerated() where i != index {
            page.closeRepository()
        }
        pages = [kept]
        activeIndex = 0
        save()
    }

    /// Closes every tab after the one at `index` (C# `PageTabBar.Tab.CloseRight`).
    func closeRight(of index: Int) {
        guard pages.indices.contains(index), index < pages.count - 1 else { return }
        for page in pages[(index + 1)...] { page.closeRepository() }
        pages.removeSubrange((index + 1)...)
        activeIndex = min(activeIndex, index)
        save()
    }

    func select(_ index: Int) {
        guard pages.indices.contains(index), index != activeIndex else { return }
        activeIndex = index
        save(deferMenuRefresh: true)
    }

    func selectNext() { select((activeIndex + 1) % pages.count) }
    func selectPrevious() { select((activeIndex - 1 + pages.count) % pages.count) }

    // MARK: - Workspaces

    /// Saves the current workspace's tabs, switches to `id`, and restores its saved tabs.
    func switchWorkspace(to id: UUID) {
        guard id != activeWorkspaceID,
              let targetIndex = workspaces.firstIndex(where: { $0.id == id }) else {
            return
        }
        syncCurrentTabsIntoActiveWorkspace()

        for page in pages {
            page.closeRepository()
        }

        activeWorkspaceID = id
        let target = workspaces[targetIndex]
        let validPaths = target.repos.filter { RepositoryEntry(path: $0).exists }

        if validPaths.isEmpty {
            pages = [attach(RepoModel())]
            activeIndex = 0
        } else {
            var restored: [RepoModel] = []
            for path in validPaths {
                let page = attach(RepoModel())
                page.openRepository(URL(fileURLWithPath: path))
                restored.append(page)
            }
            pages = restored
            if let activeRepo = target.activeRepo,
               let idx = validPaths.firstIndex(of: activeRepo) {
                activeIndex = idx
            } else {
                activeIndex = 0
            }
        }
        save()
    }

    @discardableResult
    func createWorkspace(name: String? = nil, color: String = "blue") -> Workspace {
        let baseName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (baseName?.isEmpty == false) ? baseName! : "Workspace \(workspaces.count + 1)"
        let workspace = Workspace(name: resolvedName, color: color)
        workspaces.append(workspace)
        saveWorkspaces()
        return workspace
    }

    func renameWorkspace(id: UUID, name: String) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].name = name
        saveWorkspaces()
    }

    func recolorWorkspace(id: UUID, color: String) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].color = color
        saveWorkspaces()
    }

    func moveWorkspace(id: UUID, delta: Int) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let dest = idx + delta
        guard workspaces.indices.contains(dest) else { return }
        let item = workspaces.remove(at: idx)
        workspaces.insert(item, at: dest)
        saveWorkspaces()
    }

    func deleteWorkspace(id: UUID) {
        guard id != activeWorkspaceID, workspaces.count > 1 else { return }
        workspaces.removeAll { $0.id == id }
        saveWorkspaces()
    }

    func replaceWorkspacesForSnapshot(_ items: [Workspace], activeID: UUID) {
        guard !items.isEmpty else { return }
        workspaces = items
        activeWorkspaceID = items.contains(where: { $0.id == activeID }) ? activeID : items[0].id
    }

    private func syncCurrentTabsIntoActiveWorkspace() {
        guard let idx = workspaces.firstIndex(where: { $0.id == activeWorkspaceID }) else { return }
        workspaces[idx].repos = pages.compactMap { $0.url?.path }
        workspaces[idx].activeRepo = active.url?.path
    }

    private func saveWorkspaces() {
        let store = workspaceStore
        let state = WorkspaceState(workspaces: workspaces, activeWorkspaceID: activeWorkspaceID)
        persistenceQueue.async {
            try? store.save(state)
        }
    }

    private func save(deferMenuRefresh: Bool = false) {
        syncCurrentTabsIntoActiveWorkspace()
        let wsStore = workspaceStore
        let wsState = WorkspaceState(workspaces: workspaces, activeWorkspaceID: activeWorkspaceID)
        let tabStore = sessionStore
        let tabSession = TabSession(paths: pages.map { $0.url?.path }, activeIndex: activeIndex)
        persistenceQueue.async {
            try? wsStore.save(wsState)
            try? tabStore.save(tabSession)
        }
        if deferMenuRefresh {
            deferredMenuRefreshTask?.cancel()
            deferredMenuRefreshTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                MenuCommandBridge.shared.refresh()
            }
        } else {
            deferredMenuRefreshTask?.cancel()
            MenuCommandBridge.shared.refresh()
        }
    }
}
