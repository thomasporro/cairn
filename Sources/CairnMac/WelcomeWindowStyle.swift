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
            setButtonsHidden(true, in: window)
        }

        // The main window shows WelcomeView too while a tab has no repository: give its buttons back.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window { setButtonsHidden(false, in: window) }
            super.viewWillMove(toWindow: newWindow)
        }

        private func setButtonsHidden(_ hidden: Bool, in window: NSWindow?) {
            window?.standardWindowButton(.miniaturizeButton)?.isHidden = hidden
            window?.standardWindowButton(.zoomButton)?.isHidden = hidden
        }
    }
}
