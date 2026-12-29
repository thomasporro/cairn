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
        VStack(alignment: .leading, spacing: Space.sm) {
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
            }
        }
        .font(.scaled(.body))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        case .paragraph: styled(block.text)
        case .heading(let level):
            styled(block.text)
                .font(.scaled(level == 1 ? .title2 : level == 2 ? .title3 : .headline).weight(.semibold))
                .padding(.top, Space.xs)
                .accessibilityAddTraits(.isHeader)
        case .code(let language):
            ScrollView(.horizontal) {
                Text(SyntaxHighlighter.highlight(block.plainText, language: .detect(fence: language)))
                    .font(.scaled(.callout, design: .monospaced))
                    .fixedSize()
                    .padding(Space.sm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        case .table(let rows): table(rows)
        case .image(let url, let alt): MarkdownImage(url: url, alt: alt, loads: Markdown.loadsImage(url, on: context))
        case .rule: Divider()
        }
    }

    private func styled(_ text: AttributedString) -> some View {
        var text = text
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.code) == true { text[run.range].backgroundColor = Surface.countFill }
            if run.link != nil { text[run.range].foregroundColor = Palette.accentText }
        }
        return Text(text).fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ rows: [[AttributedString]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.lg, verticalSpacing: Space.xs) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            styled(rows[row][column]).fontWeight(row == 0 ? .semibold : nil)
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
                .foregroundStyle(Palette.accentText)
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
    @State private var isPreview = false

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
