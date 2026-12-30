import GitCore
import SwiftUI

/// Markdown as Git hosts show it. Put `.environment(\.openURL, …)` around it for links to commits.
struct MarkdownText: View {
    let text: String
    let context: GitHostingContext
    let rules: [IssueTrackerRule]

    private final class Parsed {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }
    private static let cache: NSCache<NSString, Parsed> = {
        let cache = NSCache<NSString, Parsed>()
        cache.countLimit = 500
        return cache
    }()

    private var blocks: [MarkdownBlock] {
        let key = "\(context.webURL) \(rules.hashValue) \(text)" as NSString
        if let known = Self.cache.object(forKey: key) { return known.blocks }
        let parsed = Parsed(Markdown.blocks(text, links: Markdown.links(for: context, own: rules)))
        Self.cache.setObject(parsed, forKey: key)
        return parsed.blocks
    }

    var body: some View {
        let blocks = blocks
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    if block.depth > 0 { marker(block) }
                    content(block)
                }
                .padding(.leading, CGFloat(max(block.depth - 1, 0)) * Space.xl)
                .padding(.leading, CGFloat(block.quotes) * Space.md)
                .overlay(alignment: .leading) {
                    if block.quotes > 0 {
                        Rectangle().fill(Surface.hairline).frame(width: Space.xs).accessibilityHidden(true)
                    }
                }
                .foregroundStyle(block.quotes > 0 ? .secondary : .primary)
                .padding(.top, block.id == 0 ? 0 : gap(above: block, after: blocks[block.id - 1]))
            }
        }
        .font(.scaled(.body))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A heading is closer to its own text than to the one before, and a list holds together.
    private func gap(above block: MarkdownBlock, after last: MarkdownBlock) -> CGFloat {
        if case .heading(let level) = block.kind { return level <= 2 ? Space.xxl : Space.xl }
        if case .heading = last.kind { return Space.sm }
        return block.depth > 0 && last.depth > 0 ? Space.sm : Space.md
    }

    @ViewBuilder
    private func marker(_ block: MarkdownBlock) -> some View {
        Group {
            switch block.marker {
            case .bullet: Text("•").accessibilityHidden(true)
            case .number(let number): Text("\(number).").monospacedDigit()
            case .task(let isDone):
                Image(systemName: isDone ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isDone ? Palette.accentText : .secondary)
                    .accessibilityLabel(isDone ? "Done" : "To do")
            case nil: Color.clear.frame(height: 0)
            }
        }
        .frame(minWidth: Space.lg, alignment: .trailing)
        .fixedSize()
    }

    @ViewBuilder
    private func content(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .paragraph: linked(block.text, isSecondary: block.quotes > 0)
        case .heading(let level):
            VStack(alignment: .leading, spacing: Space.sm) {
                linked(block.text, style: level == 1 ? .title1 : level == 2 ? .title2 : level == 3 ? .title3 : .body, isSemibold: true)
                    .accessibilityAddTraits(.isHeader)
                if level <= 2 { Divider() }
            }
        case .code(let language):
            ScrollView(.horizontal) {
                Text(SyntaxHighlighter.highlight(block.plainText, language: .detect(fence: language)))
                    .font(.scaled(.callout, design: .monospaced))
                    .fixedSize()
                    .padding(Space.md)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        case .table(let rows): table(rows)
        case .image(let url, let alt): MarkdownImage(url: url, alt: alt, loads: Markdown.loadsImage(url, on: context))
        case .rule: Divider()
        }
    }

    private func linked(_ text: AttributedString, style: NSFont.TextStyle = .body, isSemibold: Bool = false, isSecondary: Bool = false) -> some View {
        let view = LinkedText(text, style: style, isSemibold: isSemibold, isSecondary: isSecondary)
        let baseline = view.look.baseline
        return view
            .alignmentGuide(.firstTextBaseline) { _ in baseline }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.lg, verticalSpacing: Space.sm) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            linked(rows[row][column], isSemibold: row == 0)
                        }
                    }
                    if row < rows.count - 1 { Divider() }
                }
            }
            .padding(.vertical, Space.xs)
        }
    }
}

/// A picture, or a link to it while it loads, when it fails, and when it is on a server Cairn does not ask by itself.
private struct MarkdownImage: View {
    let url: URL
    let alt: String
    let loads: Bool

    var body: some View {
        // Without the access token: it is for the host's API only.
        // shortcut: pictures of private repositories show as links, load them signed in when a host's API offers that.
        if loads, ProcessInfo.processInfo.environment["APP_STORE"] == nil {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    // Not larger than it is.
                    ViewThatFits(in: .horizontal) {
                        image
                        image.resizable().scaledToFit()
                    }
                    .accessibilityLabel(alt)
                } else { link }
            }
        } else { link }
    }

    @ViewBuilder
    private var link: some View {
        let title = alt.isEmpty ? url.lastPathComponent : alt
        if ["https", "http"].contains(url.scheme?.lowercased()) {
            Link(destination: url) { Label(title, systemImage: "photo") }
                .buttonStyle(.link)
                .linkLook()
                .help(url.absoluteString)
        } else {
            Label(title, systemImage: "photo")
        }
    }
}

/// A Markdown field with a preview, for comments and descriptions.
struct MarkdownEditor: View {
    @Binding var text: String
    let prompt: String
    let context: GitHostingContext
    let rules: [IssueTrackerRule]
    var minHeight = Layout.commitEditorMinHeight
    /// ⌘↩
    var submit: (() -> Void)?
    var focusesOnAppear = false
    @State private var isPreview = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Picker("Show", selection: $isPreview) {
                Text("Write").tag(false)
                Text("Preview").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .zoomDrawn()

            Group {
                if isPreview {
                    ScrollView {
                        MarkdownText(text: text.isEmpty ? "Nothing to preview" : text, context: context, rules: rules)
                            .padding(Space.sm)
                    }
                } else {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text)
                            .font(.scaled(.body))
                            .scrollContentBackground(.hidden)
                            .padding(Space.xs)
                            .accessibilityLabel(prompt)
                            .focused($isFocused)
                            .onAppear { if focusesOnAppear { isFocused = true } }
                            .onKeyPress(keys: [Shortcut.sendComment.key]) { press in
                                guard let submit, press.modifiers.contains(Shortcut.sendComment.modifiers) else { return .ignored }
                                submit()
                                return .handled
                            }
                        if text.isEmpty {
                            Text(prompt)
                                .font(.scaled(.body))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, Space.xs)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .frame(minHeight: minHeight, maxHeight: minHeight * 3)
            .fixedSize(horizontal: false, vertical: true)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
        }
    }
}
