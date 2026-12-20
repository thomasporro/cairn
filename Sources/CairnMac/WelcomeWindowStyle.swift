import AppKit
import SwiftUI

/// The welcome window shows only a close button, like Xcode's welcome window. The scene already
/// turns off resizing, minimizing and full screen (`CairnMacApp`); this hides the two dead buttons.
struct WelcomeWindowStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ButtonHider() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class ButtonHider: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window?.standardWindowButton(.zoomButton)?.isHidden = true
        }
    }
}
