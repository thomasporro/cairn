import AppKit
import GitCore
import SwiftUI

/// Available colour styles for Cairn's Dock icon.
///
/// Forest Jade is the compiled `AppIcon.icon` default (`NSApp.applicationIconImage = nil`), so
/// macOS renders it with full native Liquid Glass and all system looks (Dark, Clear, Tinted).
/// The other colours use pre-rendered Liquid Glass HEICs in `Contents/Resources/AppIcons/`.
struct AppIconStyle: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let hex: UInt32

    var isDefault: Bool { id == Self.defaultID }
    var swatchColor: Color { Color(hex: hex) }

    static let defaultID = "forest-jade"

    static let all: [AppIconStyle] = [
        AppIconStyle(id: "forest-jade",     name: "Forest Jade",     hex: 0x1F7059),
        AppIconStyle(id: "cobalt-blue",     name: "Cobalt Blue",     hex: 0x2661E0),
        AppIconStyle(id: "deep-indigo",     name: "Deep Indigo",     hex: 0x4238AD),
        AppIconStyle(id: "ocean-teal",      name: "Ocean Teal",      hex: 0x147A9E),
        AppIconStyle(id: "graphite-slate",  name: "Graphite Slate",  hex: 0x38404D),
        AppIconStyle(id: "warm-terracotta", name: "Warm Terracotta", hex: 0xC74F33),
        AppIconStyle(id: "amber-ochre",     name: "Amber Ochre",     hex: 0xD1801F),
        AppIconStyle(id: "crimson-berry",   name: "Crimson Berry",   hex: 0xAD2647),
        AppIconStyle(id: "plum-violet",     name: "Plum Violet",     hex: 0x7A339E),
    ]

    static func resolve(_ id: String) -> AppIconStyle {
        all.first { $0.id == id } ?? all[0]
    }

    /// Loads the pre-rendered 512x512 Liquid Glass HEIC for this style and appearance.
    func image(dark: Bool) -> NSImage? {
        let name = "icon-\(id)-\(dark ? "dark" : "light")"
        if let url = Bundle.main.url(forResource: name, withExtension: "heic", subdirectory: "AppIcons"),
           let image = NSImage(contentsOf: url)
        {
            return image
        }
        return fallbackImage(dark: dark)
    }

    private func fallbackImage(dark: Bool) -> NSImage {
        let size = NSSize(width: 512, height: 512)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 50, y: 50, width: 412, height: 412)
        let path = NSBezierPath(roundedRect: rect, xRadius: 92, yRadius: 92)
        (dark ? NSColor(hex: 0x1A1C1E) : NSColor(hex: hex)).setFill()
        path.fill()
        image.unlockFocus()
        return image
    }
}

/// Applies the selected Dock icon and follows macOS's system icon appearance
/// (Light, Dark, Clear, and Tinted — independent of Cairn's in-app Light/Dark theme).
@MainActor
final class AppIconController {
    static let shared = AppIconController()

    private var observers: [NSObjectProtocol] = []
    private var currentID: String = AppIconStyle.defaultID

    private init() {}

    func apply(id: String) {
        currentID = id
        ensureObservingSystemAppearance()
        refresh()
    }

    func refresh() {
        let style = AppIconStyle.resolve(currentID)
        let look = DockIconLook(
            iconTheme: UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme"),
            systemIsDark: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        )
        // Forest Jade is the compiled `.icon`, so macOS renders every look itself. Clear and Tinted
        // drop the background hue, so the native icon is right for every colour there too.
        NSApp.applicationIconImage = style.isDefault || look == .native ? nil : style.image(dark: look == .dark)
    }

    private func ensureObservingSystemAppearance() {
        guard observers.isEmpty else { return }
        // AppKit posts the icon style change but exports no public constant for its name.
        let iconStyleChanged = Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification")
        let sources: [(NotificationCenter, Notification.Name)] = [
            (DistributedNotificationCenter.default(), Notification.Name("AppleInterfaceThemeChangedNotification")),
            (NSWorkspace.shared.notificationCenter, iconStyleChanged),
            (.default, NSApplication.didBecomeActiveNotification),
        ]
        observers = sources.map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }
}
