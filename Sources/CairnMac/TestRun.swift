import AppKit
import GitCore

/// Snapshot and debug-bridge runs stay behind the user's windows and never take focus.
@MainActor
enum TestRun {
    static let isActive = ProcessInfo.processInfo.environment["APP_SNAPSHOT"]?.isEmpty == false
        || DebugBridgeConfig.socketPath() != nil

    /// Call before the app launches: an accessory app has no Dock icon and is not activated at launch.
    static func prepare() {
        guard isActive else { return }
        NSApplication.shared.setActivationPolicy(.accessory)
        // Every window (Settings included) drops below normal windows as soon as it exists.
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.windows.forEach(sendBehind) }
        }
    }

    /// Brings the app and `window` to the front; in a test run only shows `window`, behind everything.
    static func bringForward(_ window: NSWindow? = nil) {
        guard isActive else {
            NSApp.activate()
            window?.makeKeyAndOrderFront(nil)
            return
        }
        // Only this process believes it is active, so windows can be key and draw as active while the user's app keeps the focus.
        if !NSApp.isActive, let event = NSEvent.otherEvent(
            with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, subtype: NSEvent.EventSubtype.applicationActivated.rawValue, data1: 0, data2: 0
        ) {
            NSApp.sendEvent(event)
        }
        guard let window else { return }
        sendBehind(window)
        window.makeKeyAndOrderFront(nil)
    }

    private static func sendBehind(_ window: NSWindow) {
        let behind = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        guard window.level != behind, !window.isSheet else { return }
        window.level = behind
        window.ignoresMouseEvents = true
    }
}
