import AppKit
import SwiftUI

/// The sky with stars behind the toolbar of a nightly build: night in dark mode, dawn in light mode. It fades into
/// the page, so the toolbar keeps its usual colors. `tools/make_icon_nightly.py` draws the one in the icon.
struct NightSky: View {
    /// Drawn in the title bar: in the content, macOS would blur it away behind the toolbar.
    static func add(to window: NSWindow) {
        guard let button = window.standardWindowButton(.closeButton), let titleBar = button.superview,
              !titleBar.subviews.contains(where: { $0 is Host }) else { return }
        let host = Host(rootView: NightSky())
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        titleBar.addSubview(host, positioned: .below, relativeTo: nil)
        // The title bar is taller than the toolbar when there are tabs; the buttons are in the middle of the toolbar.
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: titleBar.topAnchor),
            host.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            host.leadingAnchor.constraint(equalTo: titleBar.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: titleBar.trailingAnchor),
        ])
    }

    /// Lets clicks through, so that the window can still be dragged.
    private final class Host: NSHostingView<NightSky> {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Surface.nightSky, Surface.nightSkyHorizon]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            ))
            // Not random: the stars stay where they are when the window changes size.
            var seed: UInt64 = 7
            func next() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(seed >> 40) / CGFloat(1 << 24)
            }
            var x: CGFloat = 0
            while x < size.width {
                let star = CGRect(x: x + next() * 16, y: next() * size.height, width: 1, height: 1)
                let isBright = next() > 0.85
                x += 16
                // At dawn only the bright stars are left, larger to show on the pale sky.
                guard isDark || isBright else { continue }
                let growth = isBright ? (isDark ? 0.5 : 0.75) : 0
                context.fill(
                    Path(ellipseIn: star.insetBy(dx: -growth, dy: -growth)),
                    with: .color(.white.opacity(isBright ? (isDark ? 0.9 : 1) : 0.25 + next() * 0.35))
                )
            }
        }
        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
