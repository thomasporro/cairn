import AppKit
import GitCore

/// Snapshot and debug-bridge runs stay behind the user's windows and never take focus.
@MainActor
enum TestRun {
    static let isActive = ProcessInfo.processInfo.environment["APP_SNAPSHOT"]?.isEmpty == false
        || DebugBridgeConfig.socketPath() != nil

    /// Badge menus that need no hover: SwiftUI only takes a made-up hover while the user's own mouse moves.
    static let showsAllBadgeMenus = ProcessInfo.processInfo.environment["CAIRN_ALL_BADGE_MENUS"] != nil

    /// The user's app, to give the focus back to.
    private static var userApp: NSRunningApplication?

    /// Call before the app launches: a prohibited app has no Dock icon, and macOS does not activate it, not even for an alert.
    static func prepare() {
        guard isActive else { return }
        // Into a file or pipe, print writes blocks that stderr cuts in half, and snap.sh looks for whole lines.
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.prohibited)
        userApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { returnFocus(from: app) }
        }
        // Every window (Settings included) drops below normal windows as soon as it exists.
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.windows.forEach(sendBehind) }
        }
        hideMenus()
        keepMenusClosed()
    }

    /// macOS opens menus above every app's windows: in a test run they open as usual, but invisible.
    /// The menu windows set their own opacity, so it is forced to 0 there.
    private static func hideMenus() {
        let setAlpha = #selector(setter: NSWindow.alphaValue)
        for name in ["NSPopupMenuWindow", "NSMenuWindowManagerWindow"] {
            guard let menuWindow = NSClassFromString(name), let method = class_getInstanceMethod(menuWindow, setAlpha) else {
                print("SELF test run hides menus: FAIL (no \(name))")
                continue
            }
            typealias SetAlpha = @convention(c) (NSWindow, Selector, CGFloat) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: SetAlpha.self)
            let hidden: @convention(block) (NSWindow, CGFloat) -> Void = { window, _ in original(window, setAlpha, 0) }
            class_replaceMethod(menuWindow, setAlpha, imp_implementationWithBlock(hidden), method_getTypeEncoding(method))
        }
    }

    /// An open menu takes the mouse and keyboard from the user's app, even an invisible one. So a context menu is only
    /// filled and announced, for the tests that read it, and never opens.
    private static func keepMenusClosed() {
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            if !MainActor.assumeIsolated({ isAnnouncingMenu }) { print("SELF test run opens no menus: FAIL") }
        }
        let open = NSSelectorFromString("_popUpContextMenu:context:event:forView:withFont:async:completionBlock:")
        guard let menuImpl = NSClassFromString("NSCocoaMenuImpl"), let method = class_getInstanceMethod(menuImpl, open) else {
            print("SELF test run keeps menus closed: not on this macOS")
            return
        }
        let announce: @convention(block) (AnyObject, NSMenu, AnyObject?, AnyObject?, AnyObject?, AnyObject?, Bool, AnyObject?) -> Void = { _, menu, _, _, _, _, _, _ in
            MainActor.assumeIsolated {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                menu.delegate?.menuWillOpen?(menu)
                isAnnouncingMenu = true
                NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
                isAnnouncingMenu = false
                NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
                menu.delegate?.menuDidClose?(menu)
            }
        }
        class_replaceMethod(menuImpl, open, imp_implementationWithBlock(announce), method_getTypeEncoding(method))
    }

    private static var isAnnouncingMenu = false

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

    private static func returnFocus(from app: NSRunningApplication?) {
        guard app == .current else {
            userApp = app
            return
        }
        print("SELF test run leaves the focus alone: FAIL (gave it back)")
        guard let userApp else { return }
        NSApp.yieldActivation(to: userApp)
        userApp.activate()
    }

    private static func sendBehind(_ window: NSWindow) {
        let behind = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        guard window.level != behind, !window.isSheet else { return }
        window.level = behind
        window.ignoresMouseEvents = true
    }
}
