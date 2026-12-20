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
            if value.appIcon != oldValue.appIcon { applyAppIcon() }
            if value.uiZoom != oldValue.uiZoom { Zoom.state.scale = value.uiZoom }
            if value.recoveryEnabled != oldValue.recoveryEnabled || value.recoveryDays != oldValue.recoveryDays { applyRecovery() }
        }
    }

    init(store: PreferencesStore? = nil, globalGitConfig: URL? = nil) {
        if let store {
            self.store = store
            self.globalGitConfig = globalGitConfig
        } else if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            self.store = PreferencesStore(fileURL: dir.appendingPathComponent("Cairn-test-preferences.json"))
            self.globalGitConfig = dir.appendingPathComponent("Cairn-test-gitconfig")
            RecoveryStore.shared.root = dir.appendingPathComponent("Cairn-test-snapshots", isDirectory: true)
        } else {
            self.store = PreferencesStore()
            self.globalGitConfig = nil
        }
        value = self.store.exists ? self.store.load() : Self.migrated()
        Zoom.state.scale = value.uiZoom
        applyRecovery()
    }

    /// Recover Lost Work follows Settings > Git; a copy that cannot be saved asks before the action goes on.
    func applyRecovery() {
        var settings = RecoveryStore.shared.settings
        settings.isEnabled = value.recoveryEnabled
        settings.retentionDays = value.recoveryDays
        RecoveryStore.shared.settings = settings
        RecoveryStore.shared.onFailure = { title, reason in
            await MainActor.run {
                guard !TestRun.isActive else { return true }
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Continue Without a Copy?"
                alert.informativeText = "Cairn saves a copy of your work before “\(title)” so you can get it back in Recover Lost Work. "
                    + "This time it couldn't: \(reason)\n\nIf you continue, what this action removes can't be recovered."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Continue Without Copy")
                alert.buttons.last?.hasDestructiveAction = true
                return alert.runModal() == .alertSecondButtonReturn
            }
        }
    }

    /// View > Zoom In / Zoom Out; beeps at the smallest and largest step.
    func stepZoom(up: Bool) {
        guard let next = AppPreferences.zoomStep(from: value.uiZoom, up: up) else { return NSSound.beep() }
        value.uiZoom = next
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

    func applyAppIcon() {
        AppIconController.shared.apply(id: value.appIcon)
    }

    /// Font for diffs and code (Settings > Appearance > Editor font).
    var codeFont: Font {
        let size = Zoom.pt(CGFloat(value.editorFontSize))
        return value.monospaceFontFamily.isEmpty
            ? .system(size: size, design: .monospaced)
            : .custom(value.monospaceFontFamily, size: size)
    }
}

/// Open a repository in other apps (C# `Native/MacOS.cs`: `open -a <app> <path>`).
extension AppSettings {
    func openInTerminal(_ folder: URL) { Self.open(folder, app: value.terminal.isEmpty ? "Terminal" : value.terminal) }

    /// Returns false when no editor is set in Settings > Tools.
    @discardableResult
    func openInEditor(_ folder: URL) -> Bool {
        guard !value.editor.isEmpty else { return false }
        Self.open(folder, app: value.editor)
        return true
    }

    static func openArgs(_ folder: URL, app: String) -> [String] { ["-a", app, folder.path] }

    private static func open(_ folder: URL, app: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = openArgs(folder, app: app)
        try? process.run()
    }
}
