import AppKit
import SwiftUI

/// Pill-style repository tab strip under the toolbar, shown when two or more tabs are open
/// (C# `Views/LauncherTabBar.axaml`).
struct RepoTabBar: View {
    var launcher: LauncherModel
    @State private var hoveredIndex: Int?
    @State private var isHoveringNewTab = false

    var body: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: 0) {
                ForEach(Array(launcher.pages.enumerated()), id: \.element.id) { index, page in
                    RepoTabItem(
                        title: page.url?.lastPathComponent ?? "New Tab",
                        fullPath: page.url?.path,
                        isWelcome: page.url == nil,
                        localChangesCount: page.localChanges.count,
                        isActive: index == launcher.activeIndex,
                        isHovered: hoveredIndex == index,
                        canCloseOthers: launcher.pages.count > 1,
                        onSelect: { launcher.select(index) },
                        onClose: { launcher.close(at: index) },
                        onCloseOthers: { launcher.closeOthers(keeping: index) },
                        canCloseRight: index < launcher.pages.count - 1,
                        onCloseRight: { launcher.closeRight(of: index) },
                        onRevealInFinder: {
                            if let url = page.url { NSWorkspace.shared.open(url) }
                        },
                        onHoverChanged: { hovering in
                            if hovering {
                                hoveredIndex = index
                            } else if hoveredIndex == index {
                                hoveredIndex = nil
                            }
                        }
                    )
                    if index < launcher.pages.count - 1 {
                        let hideDivider = index == launcher.activeIndex
                            || (index + 1) == launcher.activeIndex
                            || hoveredIndex == index
                            || hoveredIndex == (index + 1)
                        Surface.hairline
                            .frame(width: 1, height: Layout.tabDividerHeight)
                            .opacity(hideDivider ? 0 : 0.6)
                    }
                }
            }
            .padding(2)
            .frame(height: Layout.tabControlHeight)
            .background(Surface.tabTrackFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Surface.hairline.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Button {
                launcher.requestNewTab()
            } label: {
                Image(systemName: "plus")
                    .font(.scaled(.callout).weight(.medium))
                    .foregroundStyle(isHoveringNewTab ? .primary : .secondary)
                    .frame(width: Layout.tabControlHeight, height: Layout.tabControlHeight)
                    .background(isHoveringNewTab ? Surface.controlHoverFill : Color.clear, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringNewTab = $0 }
            .help("Open a repository in a new tab (⌘T)")
            .accessibilityLabel("New Tab")
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .frame(height: Layout.tabBarHeight)
        .overlay(alignment: .bottom) { Surface.hairline.opacity(0.55).frame(height: 1) }
        .gridArea("tab-bar", inset: 0)
    }
}

private struct RepoTabItem: View {
    let title: String
    let fullPath: String?
    let isWelcome: Bool
    let localChangesCount: Int
    let isActive: Bool
    let isHovered: Bool
    let canCloseOthers: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let canCloseRight: Bool
    let onCloseRight: () -> Void
    let onRevealInFinder: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.appearsActive) private var appearsActive
    @State private var isHoveringClose = false

    private var pillFill: Color {
        if isActive {
            return appearsActive ? Surface.tabActiveFill : Surface.tabActiveInactiveWindowFill
        }
        return isHovered ? Surface.tabHoverFill : Color.clear
    }

    private var titleForeground: Color {
        if isActive {
            return appearsActive ? .primary : .secondary
        }
        return isHovered ? .primary : .secondary
    }

    var body: some View {
        ZStack {
            HStack(spacing: Space.xs) {
                Image(systemName: isWelcome ? "house" : "folder")
                    .font(.scaled(.caption))
                    .foregroundStyle(isActive && appearsActive ? .secondary : .tertiary)
                Text(title)
                    .font(.scaled(.callout))
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(titleForeground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if localChangesCount > 0 {
                    Text("\(localChangesCount)")
                        .font(.scaled(.caption2).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 1)
                        .background(Surface.countFill, in: Capsule())
                }
            }
            .padding(.horizontal, Space.xxl)

            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.scaled(.caption2).weight(.semibold))
                        .foregroundStyle(isHoveringClose ? .primary : .secondary)
                        .frame(width: Layout.tabCloseButtonSize, height: Layout.tabCloseButtonSize)
                        .background(isHoveringClose ? Surface.controlHoverFill : Color.clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close Tab (⌘W)")
                .accessibilityLabel("Close Tab")
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
                .onHover { isHoveringClose = $0 }
                Spacer()
            }
            .padding(.leading, Space.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Capsule()
                .fill(pillFill)
                .shadow(color: isActive ? Surface.tabShadow : .clear, radius: 1, y: 1)
        }
        .overlay {
            if isActive {
                Capsule()
                    .strokeBorder(Surface.tabActiveBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Capsule())
        .onTapGesture(perform: onSelect)
        .onHover(perform: onHoverChanged)
        .help(fullPath ?? "New Tab")
        .contextMenu {
            Button("Close Tab", action: onClose)
            Button("Close Other Tabs", action: onCloseOthers)
                .disabled(!canCloseOthers)
            Button("Close Tabs to the Right", action: onCloseRight)
                .disabled(!canCloseRight)
            if let fullPath {
                Divider()
                Button("Show in Finder", action: onRevealInFinder)
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullPath, forType: .string)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(localChangesCount > 0 ? "\(title), \(localChangesCount) local changes" : title)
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
        // The welcome and main windows both host this; a window takes over only when there is no
        // open main window, or the two would take it from each other in a loop.
        if let window = attacher.window, launcher.mainWindow !== window, launcher.mainWindow?.isVisible != true {
            attacher.attach(to: window)
        }
        context.coordinator.isHidden = launcher.pages.count < 2
        // The strip is as tall as the zoom makes its tabs: AppKit keeps the height it was given.
        context.coordinator.view.frame.size.height = Layout.tabBarHeight
        context.coordinator.fullScreenMinHeight = Layout.tabBarHeight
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
            if Bundle.main.isNightly, window.identifier?.rawValue == "main" { NightSky.add(to: window) }
            let replaced = launcher?.mainWindow
            launcher?.mainWindow = window
            // The welcome window gave way to the main one or back: the new one takes the focus.
            if let replaced, replaced !== window { TestRun.bringForward(window) }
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
