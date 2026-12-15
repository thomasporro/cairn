import AppKit
import Foundation
import GitCore
import Observation

enum LauncherSheet: Identifiable {
    case palette
    /// `start` begins cloning right away (snapshot mode shows live output).
    case clone(url: String = "", start: Bool = false)
    /// The folder is not inside a repository; offer `git init` (C# `ViewModels/Init.cs`).
    case initRepo(URL, reason: String)
    /// Git refused the repository due to dubious ownership; offer `safe.directory` (C# `ViewModels/TrustRepository.cs`).
    case trustRepo(URL, safeDirectory: String, reason: String)
    var id: String {
        switch self {
        case .palette: "palette"
        case .clone: "clone"
        case .initRepo(let url, _): "init:\(url.path)"
        case .trustRepo(let url, _, _): "trust:\(url.path)"
        }
    }
}

/// App-level state: the open repository tabs of the main window (C# `ViewModels/Launcher.cs`).
/// Each tab is its own `RepoModel`; a tab with `url == nil` shows the welcome page.
@MainActor @Observable
final class LauncherModel {
    private(set) var pages: [RepoModel]
    private(set) var activeIndex: Int
    private let sessionStore: TabSessionStore
    /// App-level sheet over the main window (works on the welcome page too).
    var sheet: LauncherSheet?
    /// Drives the folder picker for Open Repository… from menus, toolbar, or welcome page.
    var isImportingRepository = false
    /// Set by the palette; runs once the palette sheet is gone so follow-up sheets can present.
    var pendingPaletteAction: (@MainActor () -> Void)?
    /// The main repository window, registered by `RepoTabBarAccessory`.
    weak var mainWindow: NSWindow? {
        didSet { updateMainWindowKeyState() }
    }
    /// True while the main repository window (not Settings or a sheet) is key.
    private(set) var isMainWindowKey = false

    var active: RepoModel { pages[activeIndex] }

    func updateMainWindowKeyState() {
        guard let mainWindow else {
            isMainWindowKey = false
            return
        }
        isMainWindowKey = NSApp.keyWindow === mainWindow
    }

    /// Active repository model for menu commands, or `nil` when Settings or another window is key.
    var activeRepoForMenuCommand: RepoModel? {
        guard let key = NSApp.keyWindow else { return nil }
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

    func requestOpenRepository() {
        isImportingRepository = true
    }

    func requestClone() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        sheet = .clone()
    }

    func requestCommandPalette() {
        guard let repo = activeRepoForMenuCommand, repo.activeSheet == nil else { return }
        sheet = .palette
    }

    init(sessionStore: TabSessionStore? = nil, restore: Bool = true) {
        let store = sessionStore ?? Self.defaultSessionStore()
        self.sessionStore = store
        // Snapshot runs start from one clean tab so captures are deterministic.
        let session = restore && ProcessInfo.processInfo.environment["APP_SNAPSHOT"] == nil ? store.load() : TabSession()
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
                .appendingPathComponent("SourceGit-test-open-tabs.json"))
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

    /// "Show Welcome Page": the active tab goes back to the welcome page.
    func showWelcome() {
        active.closeRepository()
        save()
    }

    func select(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        activeIndex = index
        save()
    }

    func selectNext() { select((activeIndex + 1) % pages.count) }
    func selectPrevious() { select((activeIndex - 1 + pages.count) % pages.count) }

    private func save() {
        try? sessionStore.save(TabSession(paths: pages.map { $0.url?.path }, activeIndex: activeIndex))
    }
}
