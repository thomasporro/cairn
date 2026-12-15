import SwiftUI

/// Small regex highlighter for the revision file viewer: comments, strings, numbers, keywords.
/// shortcut: one shared keyword list for all C-like/script languages; swap for a real grammar
/// (e.g. tree-sitter) if per-language accuracy matters.
enum SyntaxHighlighter {
    /// Files past this size show plain text so the preview stays fast.
    static let maxHighlightedBytes = 200_000

    private static let keywords: Set<String> = [
        "func", "let", "var", "if", "else", "for", "while", "return", "import", "struct", "class", "enum",
        "protocol", "extension", "switch", "case", "default", "break", "continue", "static", "private",
        "public", "internal", "fileprivate", "final", "init", "self", "Self", "true", "false", "nil", "null",
        "guard", "throw", "throws", "try", "catch", "async", "await", "in", "do", "def", "from", "as",
        "const", "function", "new", "this", "typeof", "interface", "type", "export", "using", "namespace",
        "void", "int", "bool", "string", "package", "fn", "pub", "mut", "impl", "use", "where", "some", "any",
        "elif", "None", "True", "False", "and", "or", "not", "is", "with", "lambda", "yield", "override",
    ]

    private static let hashCommentExtensions: Set<String> = ["py", "sh", "bash", "zsh", "rb", "yml", "yaml", "toml", "pl", "r", "mk"]

    // One alternation so earlier tokens (comments, strings) win over keywords inside them.
    nonisolated(unsafe) private static let slashTokens =
        /(\/\/[^\n]*|\/\*[\s\S]*?\*\/)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d+(?:\.\d+)?\b)|(\b[A-Za-z_]\w*\b)/
    nonisolated(unsafe) private static let hashTokens =
        /(#[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d+(?:\.\d+)?\b)|(\b[A-Za-z_]\w*\b)/

    nonisolated static func highlight(_ text: String, fileExtension: String) -> AttributedString {
        var result = AttributedString(text)
        guard text.utf8.count <= maxHighlightedBytes else { return result }
        let hash = hashCommentExtensions.contains(fileExtension.lowercased())
        let matches: [(Range<String.Index>, Color?)] = hash
            ? text.matches(of: hashTokens).map { m in (m.range, color(m.1, m.2, m.3, m.4)) }
            : text.matches(of: slashTokens).map { m in (m.range, color(m.1, m.2, m.3, m.4)) }
        for (range, color) in matches {
            guard let color,
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].foregroundColor = color
        }
        return result
    }

    nonisolated private static func color(_ comment: Substring?, _ string: Substring?, _ number: Substring?, _ word: Substring?) -> Color? {
        if comment != nil { return CodeColor.comment }
        if string != nil { return CodeColor.string }
        if number != nil { return CodeColor.number }
        if let word, keywords.contains(String(word)) { return CodeColor.keyword }
        return nil
    }
}
