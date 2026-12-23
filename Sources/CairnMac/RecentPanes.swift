import AppKit
import SwiftUI

/// The pane of the active tab. The panes of the tabs shown last are kept, so going back to one does not build it again.
/// One behind is out of the window, not hidden: its ⌘↩ would commit in the wrong repository.
struct RecentPanes<Pane: View>: NSViewRepresentable {
    let active: RepoModel
    let open: [RepoModel]
    @ViewBuilder let pane: (RepoModel) -> Pane
    /// SwiftUI updates this view only for values it reads, and copying the whole environment reads none:
    /// without this the pane stays light when the app turns dark.
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> RecentPanesView { RecentPanesView() }

    func updateNSView(_ view: RecentPanesView, context: Context) {
        // A hosting view starts a new environment: hand it this one.
        var environment = context.environment
        environment.colorScheme = colorScheme
        view.show(AnyView(pane(active).environment(\.self, environment)), of: active, keeping: open)
    }
}

final class RecentPanesView: NSView {
    private struct Pane {
        let model: RepoModel
        let host: NSHostingView<AnyView>
        /// What had the keyboard when another tab came to the front.
        weak var focus: NSResponder?
    }

    private static let limit = 5
    /// Most recent first; the first one is on screen.
    private var panes: [Pane] = []

    func show(_ content: AnyView, of model: RepoModel, keeping open: [RepoModel]) {
        panes.removeAll { pane in pane.model !== model && !open.contains { $0 === pane.model } }
        if let shown = panes.first, shown.model === model, shown.host.superview === self {
            shown.host.rootView = content
            return
        }

        // Every tab has the divider between History and the commit where the user last left it.
        let divider = panes.first.flatMap { $0.model.isShowingHistory ? Self.split(in: $0.host) : nil }.map {
            (isVertical: $0.isVertical, extent: Self.extent(of: $0))
        }
        let historyHadFocus = panes.first?.model.isHistoryFocused ?? false
        if let shown = panes.first, shown.host.superview === self,
           let focus = window?.firstResponder as? NSView, focus.isDescendant(of: shown.host) {
            panes[0].focus = focus
        }
        subviews.forEach { $0.removeFromSuperview() }

        let pane: Pane
        if let index = panes.firstIndex(where: { $0.model === model }) {
            pane = panes.remove(at: index)
            pane.host.rootView = content
        } else {
            pane = Pane(model: model, host: NSHostingView(rootView: content))
            pane.host.sizingOptions = []
            pane.host.autoresizingMask = [.width, .height]
        }
        panes.insert(pane, at: 0)
        panes.removeLast(max(0, panes.count - Self.limit))
        pane.host.frame = bounds
        addSubview(pane.host)

        // Once SwiftUI is done with this update: both change what it is drawing.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panes.first?.model === model else { return }
            if let focus = pane.focus as? NSView, focus.window != nil { self.window?.makeFirstResponder(focus) }
            if historyHadFocus { model.focusHistoryToken += 1 }
            // A pane that was away, or is new, has its split in place only after a layout.
            pane.host.layoutSubtreeIfNeeded()
            if let divider, model.isShowingHistory, let split = Self.split(in: pane.host, isVertical: divider.isVertical),
               abs(Self.extent(of: split) - divider.extent) > 1 {
                split.setPosition(divider.extent, ofDividerAt: 0)
            }
        }
    }

    /// The outermost split of the view, or the outermost with that orientation.
    static func split(in view: NSView, isVertical: Bool? = nil) -> NSSplitView? {
        if let split = view as? NSSplitView, split.arrangedSubviews.count > 1, isVertical ?? split.isVertical == split.isVertical {
            return split
        }
        return view.subviews.lazy.compactMap { Self.split(in: $0, isVertical: isVertical) }.first
    }

    private static func extent(of split: NSSplitView) -> CGFloat {
        let first = split.arrangedSubviews[0].frame
        return split.isVertical ? first.width : first.height
    }
}
