import Foundation

/// One block of a Markdown text, as people write it on Git hosts.
public struct MarkdownBlock: Identifiable, Hashable, Sendable {
    public enum Marker: Hashable, Sendable { case bullet, number(Int), task(isDone: Bool) }
    public enum Kind: Hashable, Sendable {
        case paragraph
        case heading(Int)
        /// The language after the three backticks, "" without one.
        case code(language: String)
        /// The first row has the titles.
        case table([[AttributedString]])
        case image(URL, alt: String)
        case rule
    }
    public let id: Int
    public let kind: Kind
    /// Of a paragraph or heading. Has links, and `inlinePresentationIntent` for bold, italic, code and strikethrough.
    public var text = AttributedString()
    /// In front of the first block of a list item.
    public var marker: Marker?
    /// How many lists the block is in.
    public var depth = 0
    /// How many quotes the block is in.
    public var quotes = 0

    public var plainText: String { String(text.characters) }
}

public enum Markdown {
    /// In links to a commit, which Cairn shows itself.
    public static let commitScheme = "cairn-commit"

    /// `links` turns plain text into links, such as `#45`. HTML tags are left out and their text stays.
    public static func blocks(_ markdown: String, links: [IssueTrackerRule] = []) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return [MarkdownBlock(id: 0, kind: .paragraph, text: AttributedString(markdown))]
        }
        var builder = Builder(links: links)
        for run in parsed.runs { builder.add(run, AttributedString(parsed[run.range])) }
        builder.flush()
        return builder.blocks
    }

    /// The repository's own rules first, then what the host links by itself.
    public static func links(for context: GitHostingContext, own: [IssueTrackerRule]) -> [IssueTrackerRule] {
        let server = "https://\(context.webServer)"
        // With a letter and a digit, so that neither a date nor a word becomes one.
        let commit = IssueTrackerRule(
            name: "commit", regexString: #"(?<![\w/-])(?=[0-9]*[a-f])(?=[a-f]*[0-9])([0-9a-f]{7,40})(?![\w-])"#, urlTemplate: "\(commitScheme):$1"
        )
        if context.provider == .azureDevOps {
            return own + [
                IssueTrackerRule(name: "work item", regexString: #"(?<![\w/&#])#(\d+)\b"#, urlTemplate: "\(context.azureProjectURL)/_workitems/edit/$1"),
                IssueTrackerRule(name: "pull request", regexString: #"(?<![\w/&!])!(\d+)\b"#, urlTemplate: "\(context.webURL.absoluteString)/pullrequest/$1"),
                commit,
            ]
        }
        return own + [
            IssueTrackerRule(name: "mention", regexString: #"(?<![\w/@.`-])@([A-Za-z0-9][A-Za-z0-9-]*)(?![\w/])"#, urlTemplate: "\(server)/$1"),
            IssueTrackerRule(name: "issue elsewhere", regexString: #"(?<![\w/.-])([\w-]+/[\w.-]+)#(\d+)\b"#, urlTemplate: "\(server)/$1/issues/$2"),
            // The host sends the number of a pull request on to its page.
            IssueTrackerRule(name: "issue", regexString: #"(?<![\w/&#])#(\d+)\b"#, urlTemplate: "\(context.webURL.absoluteString)/issues/$1"),
            commit,
        ]
    }

    /// The SHA in a link made by `links`.
    public static func commit(in url: URL) -> String? {
        url.scheme == commitScheme ? String(url.absoluteString.dropFirst(commitScheme.count + 1)) : nil
    }

    /// Pictures load by themselves only from the host: any other server would learn who reads the text, and when.
    public static func loadsImage(_ url: URL, on context: GitHostingContext) -> Bool {
        guard url.scheme?.lowercased() == "https", url.port == context.webURL.port, let host = url.host()?.lowercased() else { return false }
        return host == context.webHost.lowercased() || (context.webHost == "github.com" && host.hasSuffix(".githubusercontent.com"))
    }

    private struct Builder {
        let links: [IssueTrackerRule]
        var blocks: [MarkdownBlock] = []
        private var open: (id: Int, block: MarkdownBlock)?
        private var table: (id: Int, rows: [Int: [Int: AttributedString]])?
        private var startedItems: Set<Int> = []

        init(links: [IssueTrackerRule]) { self.links = links }

        mutating func add(_ run: AttributedString.Runs.Run, _ piece: AttributedString) {
            let intents = run.presentationIntent?.components ?? [], inline = run.inlinePresentationIntent ?? []
            if inline.contains(.blockHTML) { return addHTML(String(piece.characters)) }
            let text = inlineText(run, piece, inline)
            let source = String(piece.characters)
            // Without a text of its own a picture has a placeholder character.
            let images = run.imageURL.map { [(url: $0, alt: source.replacing("\u{FFFC}", with: ""))] } ?? (inline.contains(.inlineHTML) ? Self.images(in: source) : [])

            if let id = intents.first(where: { if case .table = $0.kind { true } else { false } })?.identity {
                if table?.id != id { flush(); table = (id, [:]) }
                var row = 0, column = 0
                for intent in intents {
                    switch intent.kind {
                    case .tableRow(let index): row = index
                    case .tableCell(let index): column = index
                    default: break
                    }
                }
                // A cell has no blocks, so a picture is a link there.
                let content = images.isEmpty ? text : images.reduce(into: AttributedString()) { all, image in
                    var link = AttributedString(image.alt.isEmpty ? image.url.lastPathComponent : image.alt)
                    if Self.isSafe(image.url) { link.link = image.url }
                    all += (all.characters.isEmpty ? AttributedString() : AttributedString(" ")) + link
                }
                table!.rows[row, default: [:]][column, default: AttributedString()] += content
                return
            }

            let id = intents.first?.identity ?? -1
            if open?.id != id || table != nil { start(id, intents) }
            for image in images { addImage(image.url, alt: image.alt) }
            if !images.isEmpty { return }
            open?.block.text += text
        }

        private mutating func start(_ id: Int, _ intents: [PresentationIntent.IntentType]) {
            flush()
            var kind = MarkdownBlock.Kind.paragraph, marker: MarkdownBlock.Marker?, depth = 0, quotes = 0, ordinal: Int?
            for intent in intents {
                switch intent.kind {
                case .header(let level): kind = .heading(level)
                case .codeBlock(let language): kind = .code(language: language ?? "")
                case .thematicBreak: kind = .rule
                case .blockQuote: quotes += 1
                // The innermost item comes first, and only its first block has the marker.
                case .listItem(let number): if depth == 0, startedItems.insert(intent.identity).inserted { ordinal = number }
                case .orderedList:
                    if depth == 0, let ordinal { marker = .number(ordinal) }
                    depth += 1
                case .unorderedList:
                    if depth == 0, ordinal != nil { marker = .bullet }
                    depth += 1
                default: break
                }
            }
            open = (id, MarkdownBlock(id: 0, kind: kind, marker: marker, depth: depth, quotes: quotes))
        }

        mutating func flush() {
            if let rows = table?.rows {
                table = nil
                let columns = (rows.values.flatMap(\.keys).max() ?? 0) + 1
                append(MarkdownBlock(id: 0, kind: .table(rows.keys.sorted().map { row in
                    (0..<columns).map { linked(rows[row]?[$0] ?? AttributedString()) }
                })))
            }
            guard var block = open?.block else { return }
            open = nil
            switch block.kind {
            case .rule: block.text = AttributedString()
            case .code:
                if block.text.characters.last == "\n" { block.text.characters.removeLast() }
            default:
                takeTask(from: &block)
                block.text = linked(block.text)
                // What is left of a tag or beside a picture.
                if block.marker == nil, block.plainText.allSatisfy(\.isWhitespace) { return }
            }
            append(block)
        }

        private mutating func append(_ block: MarkdownBlock) {
            blocks.append(MarkdownBlock(
                id: blocks.count, kind: block.kind, text: block.text, marker: block.marker, depth: block.depth, quotes: block.quotes
            ))
        }

        /// A picture is a block of its own: the text before it ends, and the text after it goes on below.
        private mutating func addImage(_ url: URL, alt: String) {
            guard var rest = open else { return }
            flush()
            append(MarkdownBlock(id: 0, kind: .image(url, alt: alt), depth: rest.block.depth, quotes: rest.block.quotes))
            rest.block.text = AttributedString()
            rest.block.marker = nil
            open = rest
        }

        private mutating func addHTML(_ html: String) {
            flush()
            for image in Self.images(in: html) { append(MarkdownBlock(id: 0, kind: .image(image.url, alt: image.alt))) }
            let text = html.replacing(#/<!--(?s:.*?)(-->|$)/#, with: "").replacing(#/<br */?>/#.ignoresCase(), with: "\n")
                .replacing(#/<[^>]*>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { append(MarkdownBlock(id: 0, kind: .paragraph, text: linked(AttributedString(text)))) }
        }

        private static func images(in html: String) -> [(url: URL, alt: String)] {
            html.matches(of: #/<img\b[^>]*>/#.ignoresCase()).compactMap { tag in
                func value(_ name: String) -> String? {
                    let pattern = "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']"
                    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
                    let text = String(tag.output)
                    return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { Range($0.range(at: 1), in: text) }.map { String(text[$0]) }
                }
                return value("src").flatMap(URL.init(string:)).map { ($0, value("alt") ?? "") }
            }
        }

        private func inlineText(_ run: AttributedString.Runs.Run, _ piece: AttributedString, _ inline: InlinePresentationIntent) -> AttributedString {
            // Hosts keep the line breaks of a comment.
            if inline.contains(.softBreak) || inline.contains(.lineBreak) { return AttributedString("\n") }
            if inline.contains(.inlineHTML) {
                return AttributedString(String(piece.characters).lowercased().hasPrefix("<br") ? "\n" : "")
            }
            var text = AttributedString(String(piece.characters))
            text.inlinePresentationIntent = run.inlinePresentationIntent
            // A link in a text from someone else must not start another app, nor pretend to be one of `links`.
            if let link = run.link, Self.isSafe(link) { text.link = link }
            return text
        }

        private static func isSafe(_ url: URL) -> Bool { ["https", "http", "mailto"].contains(url.scheme?.lowercased()) }

        private func takeTask(from block: inout MarkdownBlock) {
            guard block.marker != nil else { return }
            let start = block.plainText.prefix(4).lowercased()
            guard start == "[ ] " || start == "[x] " else { return }
            block.marker = .task(isDone: start == "[x] ")
            block.text.removeSubrange(..<block.text.index(block.text.startIndex, offsetByCharacters: 4))
        }

        private func linked(_ text: AttributedString) -> AttributedString {
            var result = AttributedString()
            for run in text.runs {
                var piece = AttributedString(text[run.range])
                if run.link == nil, run.inlinePresentationIntent?.contains(.code) != true {
                    for match in IssueTracker.findLinks(in: String(piece.characters), rules: links) {
                        if let range = Range(match.range, in: piece) { piece[range].link = match.url }
                    }
                }
                result += piece
            }
            return result
        }
    }
}

extension SyntaxLanguage {
    /// From the word after three backticks: a name ("python") or a file extension ("py").
    public static func detect(fence: String) -> SyntaxLanguage {
        let word = fence.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "{" }).first.map { $0.lowercased() } ?? ""
        return allCases.first { $0.rawValue.lowercased() == word } ?? detect(fileExtension: word)
    }
}
