import AppKit
import GitCore
import SwiftUI

/// The saved preferences, observable by views. Snapshot mode (APP_STORE) keeps both the file and
/// the global git config in /tmp so it never touches the user's real settings.
@Observable @MainActor
final class AppSettings {
    static let shared = AppSettings()

    let store: PreferencesStore
    /// `GIT_CONFIG_GLOBAL` override; nil means the user's real global config.
    let globalGitConfig: URL?

    var value: AppPreferences {
        didSet {
            guard value != oldValue else { return }
            try? store.save(value)
            if value.theme != oldValue.theme { applyTheme() }
        }
    }

    init(store: PreferencesStore? = nil, globalGitConfig: URL? = nil) {
        if let store {
            self.store = store
            self.globalGitConfig = globalGitConfig
        } else if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            self.store = PreferencesStore(fileURL: dir.appendingPathComponent("SourceGit-test-preferences.json"))
            self.globalGitConfig = dir.appendingPathComponent("SourceGit-test-gitconfig")
        } else {
            self.store = PreferencesStore()
            self.globalGitConfig = nil
        }
        value = self.store.exists ? self.store.load() : Self.migrated()
    }

    /// First launch after S-042: pick up the settings older builds kept in UserDefaults.
    private static func migrated() -> AppPreferences {
        var prefs = AppPreferences()
        guard ProcessInfo.processInfo.environment["APP_STORE"] == nil else { return prefs }
        let defaults = UserDefaults.standard
        if let dir = defaults.string(forKey: "defaultCloneDir") { prefs.defaultCloneDir = dir }
        if let tool = defaults.string(forKey: "externalMergeToolCommand") { prefs.mergeToolCommand = tool }
        if let mode = defaults.string(forKey: "imageDiffMode") { prefs.imageDiffMode = mode }
        return prefs
    }

    func applyTheme() {
        switch value.theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Font for diffs and code (Settings > Appearance > Editor font).
    var codeFont: Font {
        let size = CGFloat(value.editorFontSize)
        return value.monospaceFontFamily.isEmpty
            ? .system(size: size, design: .monospaced)
            : .custom(value.monospaceFontFamily, size: size)
    }
}
