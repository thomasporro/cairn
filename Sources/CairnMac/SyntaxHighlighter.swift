import GitCore
import SwiftUI

/// Maps `SyntaxLexer` tokens and `WordDiff` inline spans into `AttributedString`s
/// using `CodeColor` and `Surface` diff tokens. All methods are `nonisolated` so they
/// can run inside `Task.detached` off `@MainActor`.
enum SyntaxHighlighter {
    /// Files past this size show plain text so previews stay fast.
    static let maxHighlightedBytes = SyntaxLexer.maxHighlightedBytes
    /// Diffs past this line count skip per-line syntax coloring (still keeping inline word spans).
    static let maxHighlightedDiffLines = 4_000

    nonisolated static func highlight(_ text: String, fileExtension: String) -> AttributedString {
        let language = SyntaxLanguage.detect(fileExtension: fileExtension)
        return highlight(text, language: language)
    }

    nonisolated static func highlight(_ text: String, path: String) -> AttributedString {
        let language = SyntaxLanguage.detect(path: path)
        return highlight(text, language: language)
    }

    nonisolated static func highlight(_ text: String, language: SyntaxLanguage) -> AttributedString {
        var result = AttributedString(text)
        guard language != .plain else { return result }
        let tokens = SyntaxLexer.tokenize(text, language: language, maxBytes: maxHighlightedBytes)
        apply(tokens: tokens, to: &result, in: text)
        return result
    }

    /// Pre-renders highlighted `AttributedString`s (syntax tokens + inline word-diff spans)
    /// for all display lines of a `TextDiff`. Runs off `@MainActor`.
    nonisolated static func highlightDiff(
        _ diff: TextDiff,
        path: String,
        inlineSpans: [Int: [InlineChangeSpan]]
    ) -> [Int: AttributedString] {
        let language = diff.lines.count <= maxHighlightedDiffLines
            ? SyntaxLanguage.detect(path: path)
            : .plain
        var rendered: [Int: AttributedString] = [:]
        rendered.reserveCapacity(diff.lines.count)

        for line in diff.lines {
            guard line.type != .indicator && line.type != .none else { continue }
            let text = line.content.isEmpty ? " " : line.content
            var attr = AttributedString(text)

            if language != .plain && !line.content.isEmpty {
                let tokens = SyntaxLexer.tokenize(line.content, language: language, maxBytes: WordDiff.maxLineUTF8Bytes * 2)
                apply(tokens: tokens, to: &attr, in: line.content)
            }

            if let spans = inlineSpans[line.id], !spans.isEmpty {
                let fill: Color = line.type == .added ? Surface.diffAddedWordFill : Surface.diffDeletedWordFill
                apply(spans: spans, backgroundColor: fill, to: &attr, in: line.content)
            }

            rendered[line.id] = attr
        }
        return rendered
    }

    nonisolated private static func apply(tokens: [SyntaxToken], to attr: inout AttributedString, in text: String) {
        guard !tokens.isEmpty else { return }
        let utf8 = text.utf8
        for token in tokens {
            guard token.start >= 0, token.end <= utf8.count, token.start < token.end else { continue }
            let lowerUTF8 = utf8.index(utf8.startIndex, offsetBy: token.start)
            let upperUTF8 = utf8.index(utf8.startIndex, offsetBy: token.end)
            guard let lower = AttributedString.Index(lowerUTF8, within: attr),
                  let upper = AttributedString.Index(upperUTF8, within: attr) else { continue }
            attr[lower..<upper].foregroundColor = color(for: token.kind)
        }
    }

    nonisolated private static func apply(
        spans: [InlineChangeSpan],
        backgroundColor: Color,
        to attr: inout AttributedString,
        in text: String
    ) {
        let utf8 = text.utf8
        for span in spans {
            guard span.start >= 0, span.end <= utf8.count, span.start < span.end else { continue }
            let lowerUTF8 = utf8.index(utf8.startIndex, offsetBy: span.start)
            let upperUTF8 = utf8.index(utf8.startIndex, offsetBy: span.end)
            guard let lower = AttributedString.Index(lowerUTF8, within: attr),
                  let upper = AttributedString.Index(upperUTF8, within: attr) else { continue }
            attr[lower..<upper].backgroundColor = backgroundColor
        }
    }

    nonisolated private static func color(for kind: SyntaxTokenKind) -> Color {
        switch kind {
        case .comment: CodeColor.comment
        case .string: CodeColor.string
        case .number: CodeColor.number
        case .keyword: CodeColor.keyword
        case .type: CodeColor.type
        case .attribute: CodeColor.attribute
        }
    }
}
