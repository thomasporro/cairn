import AppKit
import SwiftUI

/// View > Zoom In / Zoom Out (⌘= ⌘- ⌘0). `Space`, `Radius`, `Layout` and `Font.scaled` read
/// `Zoom.scale`, so Observation redraws every view whose body used one of them when it changes.
enum Zoom {
    @Observable
    // Written only on the main actor (by `AppSettings`); token getters read it from Shape and Canvas code too.
    final class State: @unchecked Sendable {
        var scale: Double = 1
    }

    static let state = State()

    static var scale: CGFloat { CGFloat(state.scale) }

    /// A size in points at the current zoom, for the few views not on a token yet.
    static func pt(_ value: CGFloat) -> CGFloat { value * scale }

    /// For what takes no font and has no label to put one on: spinners, toggle buttons, switches.
    /// One size smaller below 95 %, one larger from 105 %, two from 125 %. Buttons use `zoomedButtonStyle`.
    static func controlSize(_ base: ControlSize = .regular) -> ControlSize {
        let sizes: [ControlSize] = [.mini, .small, .regular, .large, .extraLarge]
        let index = sizes.firstIndex(of: base) ?? 2
        return sizes[min(max(index + step, 0), sizes.count - 1)]
    }

    /// The text of a control of this size at the zoom; nil at 100 %, where the control picks its own.
    static func controlFont(_ size: ControlSize) -> Font? {
        scale == 1 ? nil : .system(size: (NSFont.systemFontSize(for: size.nsControlSize) * scale).rounded())
    }

    private static var step: Int {
        state.scale < 0.95 ? -1 : state.scale >= 1.25 ? 2 : state.scale >= 1.05 ? 1 : 0
    }
}

/// Bordered buttons (automatic, glass, bordered, prominent) ignore a `.font` on the button and keep
/// the control size's font: a font on their label is honored, and the bezel grows around it.
struct ZoomedButtonStyle<Base: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let base: Base

    func makeBody(configuration: Configuration) -> some View {
        ZoomedButton(configuration: configuration, base: base)
    }
}

private struct ZoomedButton<Base: PrimitiveButtonStyle>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let base: Base
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        if Zoom.scale == 1 {
            Button(configuration).buttonStyle(base)
        } else {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label.font(Zoom.controlFont(controlSize))
            }
            .buttonStyle(base)
        }
    }
}

extension View {
    /// A segmented picker, a switch, or a checkbox without a title: they ignore `.font`, and their largest
    /// control size has only 15 % bigger text. Drawn at the zoom in the room they take at it. Put it right
    /// after the initializer, before `.frame`. At 100 % it is left out.
    /// Not for text AppKit draws (a pop-up, a checkbox title): that comes out blurred, see `zoomedPopup`.
    @ViewBuilder
    func zoomDrawn() -> some View {
        if Zoom.scale == 1 {
            self
        } else {
            ZoomedLayout(scale: Zoom.scale) {
                // Its title at the system size, which the drawing then scales: not scaled twice.
                font(nil).scaleEffect(Zoom.scale, anchor: .topLeading)
            }
        }
    }

    /// A pop-up picker. Like `zoomDrawn`, but in a scaled AppKit view, so its title is drawn at the zoom
    /// and stays sharp: `scaleEffect` stretches the pop-up's bitmap.
    @ViewBuilder
    func zoomedPopup() -> some View {
        if Zoom.scale == 1 {
            self
        } else {
            ZoomedHost(scale: Zoom.scale, content: self)
        }
    }

    /// A pop-up picker row of a Form: the title as text at the zoom, only the pop-up scaled.
    /// An HStack, not `LabeledContent`, which puts a view it does not know on a line of its own.
    @ViewBuilder
    func zoomedFormPicker(_ title: String) -> some View {
        if Zoom.scale == 1 {
            self
        } else {
            HStack { Text(title); Spacer(minLength: Space.md); labelsHidden().zoomedPopup() }
        }
    }

    /// A switch row of a Form: the title as text at the zoom, only the switch scaled.
    @ViewBuilder
    func zoomedFormSwitch(_ title: String) -> some View {
        if Zoom.scale == 1 {
            self
        } else {
            HStack { Text(title); Spacer(minLength: Space.md); labelsHidden().zoomDrawn() }
        }
    }

    /// A `ContentUnavailableView`: it takes no font but on a label of its own, which lays it out differently
    /// at 100 %, so it scales as a whole. (Drawn, not resized: it sits in the middle of a big pane.)
    /// At 100 % it is left out: even a scale of 1 moves the actions of one by a few points.
    @ViewBuilder
    func zoomedEmptyState() -> some View {
        if Zoom.scale == 1 {
            self
        } else {
            scaleEffect(Zoom.scale)
        }
    }

    /// A toolbar control: the toolbar stays at system size at every zoom, like Safari's and Mail's.
    func toolbarSystemSize() -> some View {
        font(nil).buttonStyle(.automatic)
    }

    /// `.buttonStyle(.glassProminent)` and the other bordered styles, at the app zoom.
    func zoomedButtonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        buttonStyle(ZoomedButtonStyle(base: style))
    }
}

extension ControlSize {
    var nsControlSize: NSControl.ControlSize {
        switch self {
        case .mini: .mini
        case .small: .small
        case .large: .large
        case .extraLarge: .extraLarge
        default: .regular
        }
    }
}

extension View {
    /// The window roots: text and controls without a font or size of their own follow the zoom.
    /// At 100 % it sets nothing, so system parts (the toolbar, sidebar rows) keep their own defaults.
    func zoomedRoot() -> some View {
        modifier(ZoomedRoot())
    }

    /// Rows of a List: it ignores a font set above it, so each List sets its own.
    /// Explicit regular weight, as a List also drops a row font equal to the root one.
    /// `sidebar`: the List has the sidebar style, whose labels have a wider icon column.
    func zoomedListRows(sidebar: Bool = false) -> some View {
        font(Zoom.scale == 1 ? nil : .scaled(.body).weight(.regular))
            .labelStyle(ZoomedListLabelStyle(sidebar: sidebar))
    }

    /// Header of a Form section. A Form styles its headers and footers only while no font is set,
    /// and the zoomed root sets one, so they set their own when zoomed.
    func zoomedSectionHeader() -> some View {
        font(Zoom.scale == 1 ? nil : .scaled(.headline))
    }

    /// Footer text of a Form section that has no font of its own. See `zoomedSectionHeader`.
    func zoomedSectionFooter() -> some View {
        font(Zoom.scale == 1 ? nil : .scaled(.subheadline))
    }
}

private struct ZoomedRoot: ViewModifier {
    func body(content: Content) -> some View {
        // No `if`: a branch would rebuild the whole window, and its selection and scroll, on every zoom step.
        // No control size here: any write of it, even of the same value, changes the toolbar and Form switches.
        content
            .font(Zoom.scale == 1 ? nil : .scaled(.body))
            // Bordered buttons with no style of their own. (A `Link` needs `.buttonStyle(.link)` under it.)
            .buttonStyle(ZoomedButtonStyle(base: .automatic))
    }
}

extension Font {
    /// A text style at the app zoom; at 100 % it is the system style itself.
    /// (macOS ignores `dynamicTypeSize`, so the styles cannot grow on their own.)
    static func scaled(_ style: Font.TextStyle, design: Font.Design? = nil) -> Font {
        let scale = Zoom.scale
        guard scale != 1 else { return .system(style, design: design) }
        let base = NSFont.preferredFont(forTextStyle: style.nsStyle)
        let bold = base.fontDescriptor.symbolicTraits.contains(.bold)
        return .system(size: (base.pointSize * scale).rounded(), weight: bold ? .bold : nil, design: design)
    }
}

private extension Font.TextStyle {
    var nsStyle: NSFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        @unknown default: .body
        }
    }
}

/// A List puts a label's title at a fixed x (30 pt in a sidebar, 22 in other styles) with the icon
/// centered in front of it, so a zoomed icon runs into its title. At zoom this lays the label out
/// the same way at the zoomed size; at 100 % it is the List's own label.
private struct ZoomedListLabelStyle: LabelStyle {
    let sidebar: Bool

    func makeBody(configuration: Configuration) -> some View {
        if Zoom.scale == 1 {
            Label(configuration)
        } else {
            HStack(spacing: Zoom.pt(sidebar ? 4 : 6)) {
                configuration.icon.frame(width: Zoom.pt(sidebar ? 26 : 16))
                configuration.title
            }
        }
    }
}

/// The title of a `Menu` with a bezel: like a button, it ignores a `.font` around it and grows only with
/// one on its label. `Menu { … } label: { ZoomedControlLabel("Options") }`.
struct ZoomedControlLabel: View {
    let title: String
    var systemImage: String?
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        // On the Text or Label itself: a menu drops a font set around a Group.
        let font = Zoom.controlFont(controlSize)
        if let systemImage {
            Label(title, systemImage: systemImage).font(font)
        } else {
            Text(title).font(font)
        }
    }
}

/// Lays its one view out at 1 / `scale` of the room and reports `scale` times its size, for `zoomDrawn()`.
private struct ZoomedLayout: SwiftUI.Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let size = view.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 / scale }, height: proposal.height.map { $0 / scale }))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width / scale, height: bounds.height / scale)
        )
    }
}

/// Hosts a view in an AppKit view drawn at `scale`, so AppKit controls draw their text at that size.
private struct ZoomedHost<Content: View>: NSViewRepresentable {
    let scale: CGFloat
    let content: Content

    func makeNSView(context: Context) -> ZoomedHostView { ZoomedHostView() }

    func updateNSView(_ view: ZoomedHostView, context: Context) {
        view.scale = scale
        // A hosting view starts a new environment: hand it this one, font at the system size.
        view.controller.rootView = AnyView(content.font(nil).environment(\.self, context.environment))
        view.needsLayout = true
    }

    /// Its ideal size, or less where the row is narrower: a pop-up does not grow.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ZoomedHostView, context: Context) -> CGSize? {
        let inner = view.controller.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        return CGSize(width: min((inner.width * scale).rounded(.up), proposal.width ?? .infinity), height: (inner.height * scale).rounded(.up))
    }
}

private final class ZoomedHostView: NSView {
    let controller = NSHostingController(rootView: AnyView(EmptyView()))
    var scale: CGFloat = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        controller.sizingOptions = []
        addSubview(controller.view)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        // Bounds smaller than the frame: AppKit draws the subview scaled up, at full resolution.
        bounds = NSRect(x: 0, y: 0, width: frame.width / scale, height: frame.height / scale)
        controller.view.frame = bounds
    }
}
