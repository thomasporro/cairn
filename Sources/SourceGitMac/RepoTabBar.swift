import AppKit
import SwiftUI

/// Finder-style tab strip under the toolbar, shown when two or more tabs are open
/// (C# `Views/LauncherTabBar.axaml`).
struct RepoTabBar: View {
    var launcher: LauncherModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(launcher.pages.enumerated()), id: \.element.id) { index, page in
                RepoTabItem(
                    title: page.url?.lastPathComponent ?? "New Tab",
                    isActive: index == launcher.activeIndex,
                    onSelect: { launcher.select(index) },
                    onClose: { launcher.close(at: index) }
                )
                if index < launcher.pages.count - 1 {
                    Surface.hairline.frame(width: 1)
                }
            }
            Surface.hairline.frame(width: 1)
            Button("New Tab", systemImage: "plus") { launcher.newTab() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: Layout.tabBarHeight, height: Layout.tabBarHeight)
                .help("New Tab (⌘T)")
        }
        .frame(height: Layout.tabBarHeight)
        .overlay(alignment: .top) { Surface.hairline.frame(height: 1) }
        .gridArea("tab-bar", inset: 0)
    }
}

private struct RepoTabItem: View {
    let title: String
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack {
            Text(title)
                .font(.callout)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Space.xxl)
            HStack {
                Button("Close Tab", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("Close Tab (⌘W)")
                    .opacity(hovering ? 1 : 0)
                Spacer()
            }
            .padding(.leading, Space.sm)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isActive ? Color.clear : Surface.countFill, ignoresSafeAreaEdges: [])
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Close Tab", onClose)
    }
}

/// Hosts `RepoTabBar` as a titlebar accessory below the toolbar, like native window tabs,
/// so AppKit moves every split-view column down instead of drawing the strip over them.
struct RepoTabBarAccessory: NSViewRepresentable {
    var launcher: LauncherModel

    func makeCoordinator() -> NSTitlebarAccessoryViewController {
        let controller = NSTitlebarAccessoryViewController()
        controller.layoutAttribute = .bottom
        let host = NSHostingView(rootView: RepoTabBar(launcher: launcher))
        host.frame.size.height = Layout.tabBarHeight
        controller.view = host
        controller.fullScreenMinHeight = Layout.tabBarHeight
        return controller
    }

    func makeNSView(context: Context) -> WindowAttacher {
        let attacher = WindowAttacher()
        attacher.controller = context.coordinator
        attacher.launcher = launcher
        return attacher
    }

    func updateNSView(_ attacher: WindowAttacher, context: Context) {
        // RepoTabBar observes the launcher itself; only visibility is driven from here.
        attacher.launcher = launcher
        if let window = attacher.window, launcher.mainWindow !== window {
            attacher.attach(to: window)
        }
        context.coordinator.isHidden = launcher.pages.count < 2
    }

    final class WindowAttacher: NSView {
        weak var controller: NSTitlebarAccessoryViewController?
        weak var launcher: LauncherModel?
        private weak var observedWindow: NSWindow?

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach(to: window)
        }

        func attach(to window: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            observedWindow = window
            guard let window else { return }
            if let controller, !window.titlebarAccessoryViewControllers.contains(controller) {
                window.addTitlebarAccessoryViewController(controller)
            }
            launcher?.mainWindow = window
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSWindow.didBecomeKeyNotification, object: window)
            nc.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSWindow.didResignKeyNotification, object: window)
            nc.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSWindow.didEndSheetNotification, object: window)
            nc.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSApplication.didBecomeActiveNotification, object: NSApp)
            launcher?.updateMainWindowKeyState()
        }

        @objc private func windowKeyStateChanged() {
            launcher?.updateMainWindowKeyState()
        }
    }
}
