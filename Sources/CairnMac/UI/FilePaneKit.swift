import AppKit
import GitCore
import SwiftUI

// Parts shared by every pane that lists files or shows one: Local Changes, commit Changes and Files, the diff.

extension View {
    /// Bar on top of a pane. One height everywhere, so the lines under neighbouring headers meet.
    func paneHeader() -> some View {
        padding(.horizontal, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Layout.paneHeaderHeight)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
    }
}

/// Looks of a text field inside a pane header: magnifying glass, the field, then its trailing parts.
struct PaneFieldWell<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content
        }
        .textFieldStyle(.plain)
        .font(.scaled(.callout))
        .padding(.horizontal, Space.sm)
        .frame(height: Layout.paneFieldHeight)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
    }
}

/// Empties the filter of a file list. Shown only while there is one.
struct ClearFilterButton: View {
    @Binding var text: String

    var body: some View {
        if !text.isEmpty {
            Button { text = "" } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Clear file filter")
            .accessibilityLabel("Clear file filter")
        }
    }
}

/// One-letter git status. On the accent fill of a selected row it turns to the row's own text color.
struct FileStatusBadge: View {
    let letter: String
    let color: Color
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let isOnAccent = prominence == .increased
        Text(letter)
            .font(.scaled(.caption).monospaced().bold())
            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
            .foregroundStyle(isOnAccent ? AnyShapeStyle(.primary) : AnyShapeStyle(color))
            .background(
                isOnAccent ? AnyShapeStyle(.quaternary) : AnyShapeStyle(SemanticColor.badgeFill(for: color)),
                in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
            )
    }
}

/// File name, then its folder or old name in gray. The gray part is cut first, then dropped.
struct FileTitleLabel: View {
    let title: FileTitle
    /// False in a tree, where the rows above already show the folder.
    var showsFolder = true

    private var detail: String {
        showsFolder || title.detail.hasPrefix("←") ? title.detail : ""
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !detail.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    name.layoutPriority(1)
                    Text(detail)
                        .font(.scaled(.callout).weight(.regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: Layout.fileDetailMinWidth, idealWidth: Layout.fileDetailMinWidth, alignment: .leading)
                }
            }
            name
        }
        .help(title.full)
    }

    private var name: some View {
        Text(title.name)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// Folder in a changed-file tree: a click anywhere opens or closes it.
struct FolderTreeRow: View {
    let name: String
    let path: String
    let fileCount: Int
    let depth: Int
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            Button(action: toggle) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
                    .frame(width: Space.md, height: Space.md)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse \(name)" : "Expand \(name)")

            Image(systemName: isExpanded ? "folder.fill" : "folder")
                .foregroundStyle(.secondary)
                .frame(width: Space.lg)

            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)

            Spacer()

            Text("\(fileCount)")
                .font(.scaled(.caption2).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.leading, CGFloat(depth) * Space.lg)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }
}

extension FileChangeTree {
    /// Space in front of a file in a tree, so its badge lines up with the folder icons. A tree without folders needs none.
    static func fileIndent(depth: Int, hasFolders: Bool) -> CGFloat {
        CGFloat(depth) * Space.lg + (hasFolders ? Space.lg : 0)
    }
}

/// Start width of the first pane of an `HSplitView`, which ignores `idealWidth` when both panes can grow.
/// Panes with the same `name` share the width the user drags, until the app quits. It is kept at 100 %
/// and laid out at the app zoom, so the pane grows with its text.
struct SplitPaneWidth: NSViewRepresentable {
    let name: String
    let ideal: CGFloat

    @MainActor private static var widths: [String: CGFloat] = [:]

    final class Probe: NSView {
        var name = ""
        var ideal: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            // After the first layout, which is when the split takes a position.
            if window != nil { DispatchQueue.main.async { [weak self] in self?.apply() } }
        }

        func apply() {
            var view: NSView? = self
            while let current = view, !(current is NSSplitView) { view = current.superview }
            guard let split = view as? NSSplitView, split.isVertical, split.arrangedSubviews.count > 1 else { return }
            // The split runs on under the sidebar, so its first pane is wider than what shows of it.
            let hidden = split.arrangedSubviews[0].frame.width - bounds.width
            split.setPosition(hidden + (SplitPaneWidth.widths[name].map { $0 * Zoom.scale } ?? ideal), ofDividerAt: 0)
            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(
                self, selector: #selector(didResize), name: NSSplitView.didResizeSubviewsNotification, object: split
            )
        }

        @objc private func didResize(_ note: Notification) {
            // SwiftUI and window resizes move the divider too. Only a drag of it is a choice of width.
            guard let window, !window.inLiveResize, NSApp.currentEvent?.type == .leftMouseDragged else { return }
            SplitPaneWidth.widths[name] = bounds.width / Zoom.scale
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.name = name
        probe.ideal = ideal
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {
        // `ideal` is a zoomed token: a new value means a new zoom, so the pane takes its width at it.
        guard view.ideal != ideal else { return }
        view.ideal = ideal
        if view.window != nil { view.apply() }
    }
}

extension View {
    /// Runs `action` when the mouse goes down on this row. A tap, and a click in a SwiftUI `List`, only count once the
    /// button is let go, which feels slow. Not for ⌃-click, which opens the menu.
    func onPress(perform action: @escaping (NSEvent.ModifierFlags) -> Void) -> some View {
        gesture(PressGesture(onPress: action))
    }

    /// Selects a row of a `List` on press. ⌘-click and ⇧-click stay with the list.
    func selectsOnPress(perform select: @escaping () -> Void) -> some View {
        onPress { if $0.isDisjoint(with: [.command, .shift]) { select() } }
    }
}

/// Sees the press and fails at once. A SwiftUI gesture that succeeds would keep the click from the `List`,
/// and with it ⌘-click, ⇧-click and drags.
private struct PressGesture: NSGestureRecognizerRepresentable {
    let onPress: (NSEvent.ModifierFlags) -> Void

    final class Recognizer: NSGestureRecognizer {
        var onPress: (NSEvent.ModifierFlags) -> Void = { _ in }

        override func mouseDown(with event: NSEvent) {
            if !event.modifierFlags.contains(.control) { onPress(event.modifierFlags) }
            state = .failed
        }
    }

    func makeNSGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.delaysPrimaryMouseButtonEvents = false
        recognizer.onPress = onPress
        return recognizer
    }

    func updateNSGestureRecognizer(_ recognizer: Recognizer, context: Context) {
        recognizer.onPress = onPress
    }
}
