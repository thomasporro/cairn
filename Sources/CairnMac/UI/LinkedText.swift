import AppKit
import SwiftUI

/// Selectable text whose links show the hand and their address under the pointer.
/// AppKit, because a selectable SwiftUI `Text` shows the text cursor over links too.
struct LinkedText: NSViewRepresentable {
    struct Look: Equatable {
        var text: AttributedString
        var style = NSFont.TextStyle.body
        var isSemibold = false
        var isSecondary = false
        // Read here, so that a change of either draws the text again.
        var zoom = Zoom.scale
        var theme: String
    }
    let look: Look

    @MainActor
    init(_ text: AttributedString, style: NSFont.TextStyle = .body, isSemibold: Bool = false, isSecondary: Bool = false) {
        look = Look(text: text, style: style, isSemibold: isSemibold, isSecondary: isSecondary, theme: ThemeStore.shared.theme.id)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LinkedTextView {
        let view = LinkedTextView.make()
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: LinkedTextView, context: Context) {
        context.coordinator.openURL = context.environment.openURL
        // Setting the text again would drop the selection.
        guard view.look != look else { return }
        view.look = look
        view.linkTextAttributes = [
            .foregroundColor: NSColor(Palette.accentText), .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        view.textStorage?.setAttributedString(look.drawn)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: LinkedTextView, context: Context) -> CGSize? {
        view.size(in: proposal.width ?? .infinity)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction?

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            openURL?(url)
            return true
        }
    }
}

extension LinkedText.Look {
    /// From the top of the text to the line its first words stand on.
    @MainActor var baseline: CGFloat { NSLayoutManager().defaultBaselineOffset(for: font()) }

    private func font(_ intent: InlinePresentationIntent = []) -> NSFont {
        let isCode = intent.contains(.code)
        // Monospaced letters look larger than the text around them.
        let size = (NSFont.preferredFont(forTextStyle: isCode && style == .body ? .callout : style).pointSize * zoom).rounded()
        let weight: NSFont.Weight = isSemibold || intent.contains(.stronglyEmphasized) ? .semibold : .regular
        let font = isCode ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        return intent.contains(.emphasized) ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }

    @MainActor fileprivate var drawn: NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = LinkedTextView.lineSpacing
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(intent), .paragraphStyle: paragraph, .foregroundColor: isSecondary ? NSColor.secondaryLabelColor : .labelColor,
            ]
            if intent.contains(.code) { attributes[.backgroundColor] = LinkedTextView.codeFill }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                if !link.absoluteString.hasPrefix("cairn-") { attributes[.toolTip] = link.absoluteString }
            }
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return result
    }
}

final class LinkedTextView: NSTextView {
    nonisolated static let codeFill = NSColor(Surface.countFill)
    nonisolated static var lineSpacing: CGFloat { Space.xs }
    fileprivate(set) var look: LinkedText.Look?

    static func make() -> LinkedTextView {
        let storage = NSTextStorage(), layout = CodeLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = LinkedTextView(frame: .zero, textContainer: container)
        view.ownStorage = storage
        view.isEditable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        return view
    }

    /// A text view made from its parts does not keep the storage.
    private var ownStorage: NSTextStorage?
    private var isMeasuring = false

    func size(in width: CGFloat) -> CGSize {
        guard let layoutManager, let textContainer else { return .zero }
        isMeasuring = true
        defer { isMeasuring = false }
        let old = textContainer.size
        textContainer.size.width = min(max(width, 1), 100_000)
        layoutManager.ensureLayout(for: textContainer)
        // The used rect of a text with one line is as wide as the container.
        var width: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: textContainer)) { _, used, _, _, _ in width = max(width, used.maxX) }
        let height = layoutManager.usedRect(for: textContainer).height
        textContainer.size = old
        return CGSize(width: width.rounded(.up), height: height.rounded(.up))
    }

    override func mouseMoved(with event: NSEvent) {
        if isLink(at: event) { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isLink(at: event) { NSCursor.pointingHand.set() } else { super.cursorUpdate(with: event) }
    }

    private func isLink(at event: NSEvent) -> Bool {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return false }
        let point = convert(event.locationInWindow, from: nil)
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        // The nearest letter can be far away, at the end of a short line.
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return false }
        return textStorage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) != nil
    }

    override func setFrameSize(_ size: NSSize) {
        // A new container size resizes the view, which would set the container back.
        guard !isMeasuring else { return }
        super.setFrameSize(size)
        textContainer?.size.width = size.width
    }
}

/// Rounds the fill behind code.
private final class CodeLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor) {
        // The selection is drawn here too.
        guard color == LinkedTextView.codeFill else { return super.fillBackgroundRectArray(rects, count: count, forCharacterRange: range, color: color) }
        let end = textContainers.first.map { usedRect(for: $0).maxY } ?? 0
        for index in 0..<count {
            var rect = rects[index]
            // Every line but the last has the space to the next one in it.
            if rect.maxY < end - 1 { rect.size.height -= LinkedTextView.lineSpacing }
            NSBezierPath(roundedRect: rect, xRadius: Radius.badge, yRadius: Radius.badge).fill()
        }
    }
}

extension View {
    /// A link outside a text looks and points like one inside.
    func linkLook() -> some View {
        foregroundStyle(Palette.accentText).underline().pointerStyle(.link)
    }
}
