import Foundation

/// Languages supported by the pure-Swift syntax lexer.
public enum SyntaxLanguage: String, CaseIterable, Hashable, Sendable {
    case plain
    case swift
    case typescript
    case javascript
    case python
    case rust
    case go
    case cLike
    case json
    case yaml
    case html
    case css
    case markdown
    case shell
    case sql

    public static func detect(fileExtension ext: String) -> SyntaxLanguage {
        switch ext.lowercased() {
        case "swift":
            return .swift
        case "ts", "tsx", "mts", "cts":
            return .typescript
        case "js", "jsx", "mjs", "cjs":
            return .javascript
        case "py", "pyi", "pyw":
            return .python
        case "rs":
            return .rust
        case "go":
            return .go
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hxx", "m", "mm":
            return .cLike
        case "json", "jsonc":
            return .json
        case "yml", "yaml":
            return .yaml
        case "html", "htm", "xml", "xhtml", "svg", "plist", "axaml", "xaml":
            return .html
        case "css", "scss", "less":
            return .css
        case "md", "markdown":
            return .markdown
        case "sh", "bash", "zsh":
            return .shell
        case "sql":
            return .sql
        default:
            return .plain
        }
    }

    public static func detect(path: String) -> SyntaxLanguage {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == "makefile" || name == "dockerfile" || name == ".zshrc" || name == ".bashrc" || name == ".bash_profile" {
            return .shell
        }
        let ext = (name as NSString).pathExtension
        return detect(fileExtension: ext)
    }
}

/// Semantic token kind produced by `SyntaxLexer`.
public enum SyntaxTokenKind: Hashable, Sendable {
    case comment
    case string
    case number
    case keyword
    case type
    case attribute
}

/// A highlighted token with UTF-8 byte offsets `[start, end)` into the source string.
public struct SyntaxToken: Hashable, Sendable {
    public let kind: SyntaxTokenKind
    public let start: Int
    public let end: Int

    public init(kind: SyntaxTokenKind, start: Int, end: Int) {
        self.kind = kind
        self.start = start
        self.end = end
    }
}

/// Pure-Swift, zero-dependency, single-pass UTF-8 syntax lexer.
/// Runs safely off `@MainActor` with O(N) runtime and size guards.
public enum SyntaxLexer {
    /// Files larger than this return no tokens so previews stay fast.
    public static let maxHighlightedBytes = 200_000

    public static func tokenize(
        _ text: String,
        language: SyntaxLanguage,
        maxBytes: Int = maxHighlightedBytes
    ) -> [SyntaxToken] {
        guard language != .plain else { return [] }
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty && bytes.count <= maxBytes else { return [] }

        switch language {
        case .plain:
            return []
        case .json:
            return lexJSON(bytes)
        case .yaml:
            return lexYAML(bytes)
        case .html:
            return lexHTML(bytes)
        case .css:
            return lexCSS(bytes)
        case .markdown:
            return lexMarkdown(bytes)
        case .sql:
            return lexSQL(bytes)
        case .shell:
            return lexShell(bytes)
        case .python:
            return lexPython(bytes)
        case .swift, .typescript, .javascript, .rust, .go, .cLike:
            return lexCFamily(bytes, language: language)
        }
    }

    // MARK: - C-family (Swift, TS/JS, Rust, Go, C/C++/ObjC)

    private static func lexCFamily(_ bytes: [UInt8], language: SyntaxLanguage) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let keywords = keywordSet(for: language)
        let types = typeSet(for: language)
        let count = bytes.count
        var i = 0

        while i < count {
            let b = bytes[i]

            // Line comment //
            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2F {
                let start = i
                i += 2
                while i < count && bytes[i] != 0x0A { i += 1 }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            // Block comment /* ... */ (supports nesting for Swift and Rust)
            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2A {
                let start = i
                i += 2
                let allowNesting = (language == .swift || language == .rust)
                var depth = 1
                while i < count && depth > 0 {
                    if allowNesting && bytes[i] == 0x2F && i + 1 < count && bytes[i + 1] == 0x2A {
                        depth += 1
                        i += 2
                    } else if bytes[i] == 0x2A && i + 1 < count && bytes[i + 1] == 0x2F {
                        depth -= 1
                        i += 2
                    } else {
                        i += 1
                    }
                }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            // Strings: "...", '...', or template/raw `...`
            if b == 0x22 || b == 0x27 || (b == 0x60 && (language == .javascript || language == .typescript || language == .go)) {
                let start = i
                // Triple-quoted strings in Swift
                if language == .swift && b == 0x22 && i + 2 < count && bytes[i + 1] == 0x22 && bytes[i + 2] == 0x22 {
                    i += 3
                    while i < count {
                        if bytes[i] == 0x5C {
                            i += 2
                        } else if bytes[i] == 0x22 && i + 2 < count && bytes[i + 1] == 0x22 && bytes[i + 2] == 0x22 {
                            i += 3
                            break
                        } else {
                            i += 1
                        }
                    }
                    tokens.append(SyntaxToken(kind: .string, start: start, end: min(i, count)))
                    continue
                }
                // Rust lifetimes like 'a should not be treated as a string literal
                if language == .rust && b == 0x27 {
                    if let end = scanRustCharOrLifetime(bytes, start: i) {
                        tokens.append(SyntaxToken(kind: end.isChar ? .string : .attribute, start: start, end: end.index))
                        i = end.index
                        continue
                    }
                }
                i = scanQuotedString(bytes, start: i, quote: b, allowMultiline: b == 0x60)
                tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                continue
            }

            // Attributes / directives:
            // Swift/TS/JS/ObjC: @Identifier
            if b == 0x40 && i + 1 < count && isIdentStart(bytes[i + 1]) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                continue
            }

            // Rust attribute: #[...] or #![...]
            if language == .rust && b == 0x23 && i + 1 < count && (bytes[i + 1] == 0x5B || (bytes[i + 1] == 0x21 && i + 2 < count && bytes[i + 2] == 0x5B)) {
                let start = i
                while i < count && bytes[i] != 0x5D && bytes[i] != 0x0A { i += 1 }
                if i < count && bytes[i] == 0x5D { i += 1 }
                tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                continue
            }

            // Swift #directive (#if, #available, #Preview) or C/C++/ObjC preprocessor (#include, #define)
            if (language == .swift || language == .cLike) && b == 0x23 && i + 1 < count && isIdentStart(bytes[i + 1]) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                continue
            }

            // Numbers
            if isDigit(b) && (i == 0 || !isIdentContinue(bytes[i - 1])) {
                let start = i
                i = scanNumber(bytes, start: i)
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            // Identifiers / Keywords / Types
            if isIdentStart(b) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                let word = String(decoding: bytes[start..<i], as: UTF8.self)
                if keywords.contains(word) {
                    tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                } else if types.contains(word) || (isUpperASCII(bytes[start]) && word.count > 1 && word.contains(where: { $0.isLowercase })) {
                    tokens.append(SyntaxToken(kind: .type, start: start, end: i))
                }
                continue
            }

            i += 1
        }

        return tokens
    }

    private static func scanRustCharOrLifetime(_ bytes: [UInt8], start: Int) -> (index: Int, isChar: Bool)? {
        let count = bytes.count
        var i = start + 1
        guard i < count else { return nil }
        if bytes[i] == 0x5C {
            // Escaped char literal like '\n' or '\u{...}'
            i += 2
            while i < count && bytes[i] != 0x27 && bytes[i] != 0x0A { i += 1 }
            if i < count && bytes[i] == 0x27 {
                return (i + 1, true)
            }
            return nil
        }
        // Single char literal 'x'
        if i + 1 < count && bytes[i + 1] == 0x27 {
            return (i + 2, true)
        }
        // Lifetime 'a or 'static
        if isIdentStart(bytes[i]) {
            while i < count && isIdentContinue(bytes[i]) { i += 1 }
            return (i, false)
        }
        return nil
    }

    // MARK: - Python

    private static func lexPython(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let keywords = keywordSet(for: .python)
        let types = typeSet(for: .python)
        let count = bytes.count
        var i = 0

        while i < count {
            let b = bytes[i]

            if b == 0x23 { // # comment
                let start = i
                while i < count && bytes[i] != 0x0A { i += 1 }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x40 && i + 1 < count && isIdentStart(bytes[i + 1]) { // @decorator
                let start = i
                i += 1
                while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2E) { i += 1 }
                tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                continue
            }

            if b == 0x22 || b == 0x27 {
                let start = i
                if i + 2 < count && bytes[i + 1] == b && bytes[i + 2] == b {
                    i += 3
                    while i < count {
                        if bytes[i] == 0x5C {
                            i += 2
                        } else if bytes[i] == b && i + 2 < count && bytes[i + 1] == b && bytes[i + 2] == b {
                            i += 3
                            break
                        } else {
                            i += 1
                        }
                    }
                    tokens.append(SyntaxToken(kind: .string, start: start, end: min(i, count)))
                } else {
                    i = scanQuotedString(bytes, start: i, quote: b, allowMultiline: false)
                    tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                }
                continue
            }

            if isDigit(b) && (i == 0 || !isIdentContinue(bytes[i - 1])) {
                let start = i
                i = scanNumber(bytes, start: i)
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            if isIdentStart(b) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                let word = String(decoding: bytes[start..<i], as: UTF8.self)
                if keywords.contains(word) {
                    tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                } else if types.contains(word) || (isUpperASCII(bytes[start]) && word.count > 1 && word.contains(where: { $0.isLowercase })) {
                    tokens.append(SyntaxToken(kind: .type, start: start, end: i))
                }
                continue
            }

            i += 1
        }

        return tokens
    }

    // MARK: - JSON

    private static func lexJSON(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let count = bytes.count
        var i = 0

        while i < count {
            let b = bytes[i]

            // JSONC comments
            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2F {
                let start = i
                while i < count && bytes[i] != 0x0A { i += 1 }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }
            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2A {
                let start = i
                i += 2
                while i < count {
                    if bytes[i] == 0x2A && i + 1 < count && bytes[i + 1] == 0x2F {
                        i += 2
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x22 {
                let start = i
                i = scanQuotedString(bytes, start: i, quote: 0x22, allowMultiline: false)
                // Look ahead past whitespace to see if this string is an object key ("key":)
                var look = i
                while look < count && (bytes[look] == 0x20 || bytes[look] == 0x09) { look += 1 }
                let isKey = look < count && bytes[look] == 0x3A
                tokens.append(SyntaxToken(kind: isKey ? .attribute : .string, start: start, end: i))
                continue
            }

            if isDigit(b) || (b == 0x2D && i + 1 < count && isDigit(bytes[i + 1])) {
                let start = i
                if b == 0x2D { i += 1 }
                i = scanNumber(bytes, start: i)
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            if isIdentStart(b) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                let word = String(decoding: bytes[start..<i], as: UTF8.self)
                if word == "true" || word == "false" || word == "null" {
                    tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                }
                continue
            }

            i += 1
        }
        return tokens
    }

    // MARK: - YAML

    private static func lexYAML(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let count = bytes.count
        var i = 0

        while i < count {
            let lineStart = i
            while i < count && bytes[i] != 0x0A { i += 1 }
            let lineEnd = i
            if i < count && bytes[i] == 0x0A { i += 1 }

            var pos = lineStart
            while pos < lineEnd && (bytes[pos] == 0x20 || bytes[pos] == 0x09) { pos += 1 }
            if pos >= lineEnd { continue }

            // Comment line
            if bytes[pos] == 0x23 {
                tokens.append(SyntaxToken(kind: .comment, start: pos, end: lineEnd))
                continue
            }

            // Document separator --- or ...
            if lineEnd - pos >= 3 && ((bytes[pos] == 0x2D && bytes[pos + 1] == 0x2D && bytes[pos + 2] == 0x2D)
                || (bytes[pos] == 0x2E && bytes[pos + 1] == 0x2E && bytes[pos + 2] == 0x2E)) {
                tokens.append(SyntaxToken(kind: .keyword, start: pos, end: pos + 3))
                continue
            }

            // Skip list bullet "- "
            if bytes[pos] == 0x2D && pos + 1 < lineEnd && bytes[pos + 1] == 0x20 {
                pos += 2
                while pos < lineEnd && bytes[pos] == 0x20 { pos += 1 }
            }

            // Check for key: value
            if let colon = findYAMLColon(bytes, start: pos, end: lineEnd) {
                if colon > pos {
                    tokens.append(SyntaxToken(kind: .attribute, start: pos, end: colon))
                }
                pos = colon + 1
            }

            // Scan value portion
            while pos < lineEnd {
                let b = bytes[pos]
                if b == 0x23 && (pos == lineStart || bytes[pos - 1] == 0x20 || bytes[pos - 1] == 0x09) {
                    tokens.append(SyntaxToken(kind: .comment, start: pos, end: lineEnd))
                    break
                }
                if b == 0x22 || b == 0x27 {
                    let start = pos
                    pos = scanQuotedString(bytes, start: pos, quote: b, allowMultiline: false)
                    tokens.append(SyntaxToken(kind: .string, start: start, end: min(pos, lineEnd)))
                    continue
                }
                if isDigit(b) && (pos == lineStart || !isIdentContinue(bytes[pos - 1])) {
                    let start = pos
                    pos = scanNumber(bytes, start: pos)
                    if pos >= lineEnd || bytes[pos] == 0x20 || bytes[pos] == 0x2C || bytes[pos] == 0x5D || bytes[pos] == 0x7D {
                        tokens.append(SyntaxToken(kind: .number, start: start, end: min(pos, lineEnd)))
                    }
                    continue
                }
                if isIdentStart(b) {
                    let start = pos
                    pos += 1
                    while pos < lineEnd && isIdentContinue(bytes[pos]) { pos += 1 }
                    let word = String(decoding: bytes[start..<pos], as: UTF8.self)
                    if word == "true" || word == "false" || word == "null" || word == "yes" || word == "no" {
                        tokens.append(SyntaxToken(kind: .keyword, start: start, end: pos))
                    }
                    continue
                }
                pos += 1
            }
        }
        return tokens
    }

    private static func findYAMLColon(_ bytes: [UInt8], start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            let b = bytes[i]
            if b == 0x22 || b == 0x27 || b == 0x23 { return nil }
            if b == 0x3A && (i + 1 == end || bytes[i + 1] == 0x20 || bytes[i + 1] == 0x09) {
                return i
            }
            i += 1
        }
        return nil
    }

    // MARK: - HTML / XML

    private static func lexHTML(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let count = bytes.count
        var i = 0

        while i < count {
            if bytes[i] == 0x3C { // <
                // Comment <!-- ... -->
                if i + 3 < count && bytes[i + 1] == 0x21 && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
                    let start = i
                    i += 4
                    while i < count {
                        if bytes[i] == 0x2D && i + 2 < count && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                    continue
                }

                // Tag
                i += 1
                if i < count && (bytes[i] == 0x2F || bytes[i] == 0x21 || bytes[i] == 0x3F) {
                    i += 1
                }
                // Tag name
                let tagStart = i
                while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2D || bytes[i] == 0x3A) {
                    i += 1
                }
                if i > tagStart {
                    tokens.append(SyntaxToken(kind: .keyword, start: tagStart, end: i))
                }

                // Attributes inside tag until '>'
                while i < count && bytes[i] != 0x3E {
                    let b = bytes[i]
                    if b == 0x22 || b == 0x27 {
                        let start = i
                        i = scanQuotedString(bytes, start: i, quote: b, allowMultiline: true)
                        tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                    } else if isIdentStart(b) {
                        let start = i
                        i += 1
                        while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2D || bytes[i] == 0x3A) {
                            i += 1
                        }
                        tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                    } else {
                        i += 1
                    }
                }
                if i < count && bytes[i] == 0x3E { i += 1 }
                continue
            }
            i += 1
        }
        return tokens
    }

    // MARK: - CSS

    private static func lexCSS(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let count = bytes.count
        var i = 0
        var inBlock = false

        while i < count {
            let b = bytes[i]

            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2A {
                let start = i
                i += 2
                while i < count {
                    if bytes[i] == 0x2A && i + 1 < count && bytes[i + 1] == 0x2F {
                        i += 2
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x7B { inBlock = true; i += 1; continue }
            if b == 0x7D { inBlock = false; i += 1; continue }

            if b == 0x22 || b == 0x27 {
                let start = i
                i = scanQuotedString(bytes, start: i, quote: b, allowMultiline: false)
                tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                continue
            }

            // @media, @import, @keyframes
            if b == 0x40 && i + 1 < count && isIdentStart(bytes[i + 1]) {
                let start = i
                i += 1
                while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2D) { i += 1 }
                tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                continue
            }

            // Hex color #fff
            if inBlock && b == 0x23 && i + 1 < count && isHexDigit(bytes[i + 1]) {
                let start = i
                i += 1
                while i < count && isHexDigit(bytes[i]) { i += 1 }
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            // Numbers + units (e.g. 16px, 1.5rem)
            if isDigit(b) && (i == 0 || !isIdentContinue(bytes[i - 1])) {
                let start = i
                i = scanNumber(bytes, start: i)
                while i < count && (isAlpha(bytes[i]) || bytes[i] == 0x25) { i += 1 }
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            // Class/ID selectors outside block, or property names inside block
            if (b == 0x2E || b == 0x23) && !inBlock && i + 1 < count && isIdentStart(bytes[i + 1]) {
                let start = i
                i += 1
                while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2D) { i += 1 }
                tokens.append(SyntaxToken(kind: .type, start: start, end: i))
                continue
            }

            if isIdentStart(b) || (b == 0x2D && i + 1 < count && bytes[i + 1] == 0x2D) {
                let start = i
                i += 1
                while i < count && (isIdentContinue(bytes[i]) || bytes[i] == 0x2D) { i += 1 }
                if inBlock {
                    var look = i
                    while look < count && (bytes[look] == 0x20 || bytes[look] == 0x09) { look += 1 }
                    if look < count && bytes[look] == 0x3A {
                        tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                    }
                }
                continue
            }

            i += 1
        }
        return tokens
    }

    // MARK: - Markdown

    private static func lexMarkdown(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let count = bytes.count
        var i = 0
        var inCodeFence = false

        while i < count {
            let lineStart = i
            while i < count && bytes[i] != 0x0A { i += 1 }
            let lineEnd = i
            if i < count && bytes[i] == 0x0A { i += 1 }

            // Code fence ```
            if lineEnd - lineStart >= 3 && bytes[lineStart] == 0x60 && bytes[lineStart + 1] == 0x60 && bytes[lineStart + 2] == 0x60 {
                inCodeFence.toggle()
                tokens.append(SyntaxToken(kind: .comment, start: lineStart, end: lineEnd))
                continue
            }
            if inCodeFence {
                tokens.append(SyntaxToken(kind: .string, start: lineStart, end: lineEnd))
                continue
            }

            // Heading # ...
            if lineStart < lineEnd && bytes[lineStart] == 0x23 {
                tokens.append(SyntaxToken(kind: .keyword, start: lineStart, end: lineEnd))
                continue
            }

            // Blockquote > ...
            if lineStart < lineEnd && bytes[lineStart] == 0x3E {
                tokens.append(SyntaxToken(kind: .comment, start: lineStart, end: lineEnd))
                continue
            }

            // Inline `code`
            var pos = lineStart
            while pos < lineEnd {
                if bytes[pos] == 0x60 {
                    let start = pos
                    pos += 1
                    while pos < lineEnd && bytes[pos] != 0x60 { pos += 1 }
                    if pos < lineEnd {
                        pos += 1
                        tokens.append(SyntaxToken(kind: .string, start: start, end: pos))
                    }
                } else {
                    pos += 1
                }
            }
        }
        return tokens
    }

    // MARK: - Shell

    private static func lexShell(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let keywords = keywordSet(for: .shell)
        let count = bytes.count
        var i = 0

        while i < count {
            let b = bytes[i]

            if b == 0x23 && (i == 0 || bytes[i - 1] == 0x20 || bytes[i - 1] == 0x09 || bytes[i - 1] == 0x0A || bytes[i - 1] == 0x3B) {
                let start = i
                while i < count && bytes[i] != 0x0A { i += 1 }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x22 || b == 0x27 {
                let start = i
                i = scanQuotedString(bytes, start: i, quote: b, allowMultiline: false)
                tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                continue
            }

            // Variable $VAR or ${VAR}
            if b == 0x24 && i + 1 < count {
                let start = i
                i += 1
                if bytes[i] == 0x7B {
                    while i < count && bytes[i] != 0x7D && bytes[i] != 0x0A { i += 1 }
                    if i < count && bytes[i] == 0x7D { i += 1 }
                } else {
                    while i < count && isIdentContinue(bytes[i]) { i += 1 }
                }
                tokens.append(SyntaxToken(kind: .attribute, start: start, end: i))
                continue
            }

            if isDigit(b) && (i == 0 || !isIdentContinue(bytes[i - 1])) {
                let start = i
                i = scanNumber(bytes, start: i)
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            if isIdentStart(b) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                let word = String(decoding: bytes[start..<i], as: UTF8.self)
                if keywords.contains(word) {
                    tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                }
                continue
            }

            i += 1
        }
        return tokens
    }

    // MARK: - SQL

    private static func lexSQL(_ bytes: [UInt8]) -> [SyntaxToken] {
        var tokens: [SyntaxToken] = []
        let keywords = keywordSet(for: .sql)
        let types = typeSet(for: .sql)
        let count = bytes.count
        var i = 0

        while i < count {
            let b = bytes[i]

            if b == 0x2D && i + 1 < count && bytes[i + 1] == 0x2D {
                let start = i
                while i < count && bytes[i] != 0x0A { i += 1 }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x2F && i + 1 < count && bytes[i + 1] == 0x2A {
                let start = i
                i += 2
                while i < count {
                    if bytes[i] == 0x2A && i + 1 < count && bytes[i + 1] == 0x2F {
                        i += 2
                        break
                    }
                    i += 1
                }
                tokens.append(SyntaxToken(kind: .comment, start: start, end: i))
                continue
            }

            if b == 0x27 {
                let start = i
                i += 1
                while i < count {
                    if bytes[i] == 0x27 {
                        if i + 1 < count && bytes[i + 1] == 0x27 {
                            i += 2 // escaped ''
                        } else {
                            i += 1
                            break
                        }
                    } else {
                        i += 1
                    }
                }
                tokens.append(SyntaxToken(kind: .string, start: start, end: i))
                continue
            }

            if isDigit(b) && (i == 0 || !isIdentContinue(bytes[i - 1])) {
                let start = i
                i = scanNumber(bytes, start: i)
                tokens.append(SyntaxToken(kind: .number, start: start, end: i))
                continue
            }

            if isIdentStart(b) {
                let start = i
                i += 1
                while i < count && isIdentContinue(bytes[i]) { i += 1 }
                let upper = String(decoding: bytes[start..<i], as: UTF8.self).uppercased()
                if keywords.contains(upper) {
                    tokens.append(SyntaxToken(kind: .keyword, start: start, end: i))
                } else if types.contains(upper) {
                    tokens.append(SyntaxToken(kind: .type, start: start, end: i))
                }
                continue
            }

            i += 1
        }
        return tokens
    }

    // MARK: - Helpers

    private static func scanQuotedString(_ bytes: [UInt8], start: Int, quote: UInt8, allowMultiline: Bool) -> Int {
        let count = bytes.count
        var i = start + 1
        while i < count {
            let b = bytes[i]
            if b == 0x5C {
                i += 2
                continue
            }
            if b == quote {
                return i + 1
            }
            if !allowMultiline && b == 0x0A {
                return i
            }
            i += 1
        }
        return min(i, count)
    }

    private static func scanNumber(_ bytes: [UInt8], start: Int) -> Int {
        let count = bytes.count
        var i = start
        if bytes[i] == 0x30 && i + 1 < count && (bytes[i + 1] == 0x78 || bytes[i + 1] == 0x58) {
            i += 2
            while i < count && (isHexDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
            return i
        }
        while i < count && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
        if i + 1 < count && bytes[i] == 0x2E && isDigit(bytes[i + 1]) {
            i += 1
            while i < count && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
        }
        if i < count && (bytes[i] == 0x65 || bytes[i] == 0x45) {
            var e = i + 1
            if e < count && (bytes[e] == 0x2B || bytes[e] == 0x2D) { e += 1 }
            if e < count && isDigit(bytes[e]) {
                i = e
                while i < count && (isDigit(bytes[i]) || bytes[i] == 0x5F) { i += 1 }
            }
        }
        return i
    }

    private static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
    private static func isUpperASCII(_ b: UInt8) -> Bool { b >= 0x41 && b <= 0x5A }
    private static func isAlpha(_ b: UInt8) -> Bool { (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) }
    private static func isIdentStart(_ b: UInt8) -> Bool { isAlpha(b) || b == 0x5F }
    private static func isIdentContinue(_ b: UInt8) -> Bool { isAlpha(b) || isDigit(b) || b == 0x5F }
    private static func isHexDigit(_ b: UInt8) -> Bool {
        isDigit(b) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
    }

    // MARK: - Language Tables

    private static func keywordSet(for language: SyntaxLanguage) -> Set<String> {
        switch language {
        case .swift:
            return [
                "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class",
                "continue", "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
                "false", "fileprivate", "final", "for", "func", "get", "guard", "if", "import", "in",
                "indirect", "infix", "init", "inout", "internal", "is", "isolated", "lazy", "let", "mutating",
                "nil", "nonisolated", "nonmutating", "open", "operator", "optional", "override", "package",
                "postfix", "prefix", "private", "protocol", "public", "repeat", "rethrows", "return", "self",
                "Self", "sending", "set", "some", "static", "struct", "subscript", "super", "switch", "throw",
                "throws", "true", "try", "typealias", "unowned", "var", "weak", "where", "while",
            ]
        case .typescript, .javascript:
            return [
                "abstract", "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
                "debugger", "declare", "default", "delete", "do", "else", "enum", "export", "extends", "false",
                "finally", "for", "from", "function", "get", "if", "implements", "import", "in", "instanceof",
                "interface", "is", "keyof", "let", "namespace", "new", "null", "of", "override", "private",
                "protected", "public", "readonly", "return", "satisfies", "set", "static", "super", "switch",
                "this", "throw", "true", "try", "type", "typeof", "undefined", "var", "void", "while", "with", "yield",
            ]
        case .python:
            return [
                "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class", "continue",
                "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import",
                "in", "is", "lambda", "match", "nonlocal", "not", "or", "pass", "raise", "return", "try",
                "while", "with", "yield",
            ]
        case .rust:
            return [
                "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
                "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
                "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe",
                "use", "where", "while",
            ]
        case .go:
            return [
                "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "false",
                "for", "func", "go", "goto", "if", "import", "interface", "iota", "map", "nil", "package",
                "range", "return", "select", "struct", "switch", "true", "type", "var",
            ]
        case .cLike:
            return [
                "auto", "break", "case", "catch", "class", "const", "constexpr", "continue", "default", "delete",
                "do", "else", "enum", "explicit", "extern", "false", "for", "friend", "goto", "if", "inline",
                "mutable", "namespace", "new", "nil", "NO", "noexcept", "nullptr", "operator", "override",
                "private", "protected", "public", "register", "return", "self", "signed", "sizeof", "static",
                "struct", "super", "switch", "template", "this", "throw", "true", "try", "typedef", "typename",
                "union", "unsigned", "using", "virtual", "volatile", "while", "YES",
            ]
        case .shell:
            return [
                "break", "case", "continue", "do", "done", "elif", "else", "esac", "export", "fi", "for",
                "function", "if", "in", "local", "readonly", "return", "set", "shift", "then", "unset", "until", "while",
            ]
        case .sql:
            return [
                "ADD", "ALL", "ALTER", "AND", "AS", "ASC", "BEGIN", "BETWEEN", "BY", "CASE", "CHECK", "COLUMN",
                "COMMIT", "CONSTRAINT", "CREATE", "CROSS", "DEFAULT", "DELETE", "DESC", "DISTINCT", "DROP",
                "ELSE", "END", "EXISTS", "FALSE", "FOREIGN", "FROM", "FULL", "GROUP", "HAVING", "IF", "IN",
                "INDEX", "INNER", "INSERT", "INTO", "IS", "JOIN", "KEY", "LEFT", "LIKE", "LIMIT", "NOT", "NULL",
                "OFFSET", "ON", "OR", "ORDER", "OUTER", "PRIMARY", "REFERENCES", "RIGHT", "ROLLBACK", "SELECT",
                "SET", "TABLE", "THEN", "TRANSACTION", "TRUE", "UNION", "UNIQUE", "UPDATE", "VALUES", "VIEW",
                "WHEN", "WHERE", "WITH",
            ]
        default:
            return []
        }
    }

    private static func typeSet(for language: SyntaxLanguage) -> Set<String> {
        switch language {
        case .swift:
            return ["Any", "AnyObject", "Array", "Bool", "Character", "Data", "Date", "Dictionary", "Double", "Float", "Int", "Int8", "Int16", "Int32", "Int64", "Never", "Optional", "Result", "Set", "String", "UInt", "UInt8", "URL", "UUID", "Void"]
        case .typescript, .javascript:
            return ["Array", "BigInt", "Boolean", "Date", "Error", "Map", "Number", "Object", "Promise", "Record", "RegExp", "Set", "String", "Symbol", "any", "boolean", "never", "number", "object", "string", "unknown"]
        case .python:
            return ["Any", "Callable", "Dict", "List", "Optional", "Sequence", "Set", "Tuple", "Union", "bool", "bytes", "dict", "float", "int", "list", "object", "set", "str", "tuple"]
        case .rust:
            return ["Box", "Option", "Result", "String", "Vec", "bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize", "str", "u8", "u16", "u32", "u64", "u128", "usize"]
        case .go:
            return ["any", "bool", "byte", "comparable", "complex64", "complex128", "error", "float32", "float64", "int", "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr"]
        case .cLike:
            return ["BOOL", "NSArray", "NSDictionary", "NSInteger", "NSObject", "NSString", "NSURL", "bool", "char", "double", "float", "id", "int", "int8_t", "int16_t", "int32_t", "int64_t", "long", "short", "size_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t", "void"]
        case .sql:
            return ["BIGINT", "BLOB", "BOOLEAN", "CHAR", "DATE", "DATETIME", "DECIMAL", "DOUBLE", "FLOAT", "INT", "INTEGER", "JSON", "JSONB", "NUMERIC", "REAL", "SMALLINT", "TEXT", "TIME", "TIMESTAMP", "UUID", "VARCHAR"]
        default:
            return []
        }
    }
}
