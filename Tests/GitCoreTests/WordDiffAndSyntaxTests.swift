import Foundation
import GitCore
import Testing

// MARK: - WordDiff Tests

@Test func wordDiffHighlightsChangedTokenInLine() {
    let old = "let count = 42"
    let new = "let count = 99"
    let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)

    #expect(extract(old, spans: oldSpans) == ["42"])
    #expect(extract(new, spans: newSpans) == ["99"])
}

@Test func wordDiffHighlightsMultipleDisjointEdits() {
    let old = "func greet(name: String) -> Int"
    let new = "func welcome(name: String) -> Bool"
    let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)

    #expect(extract(old, spans: oldSpans) == ["greet", "Int"])
    #expect(extract(new, spans: newSpans) == ["welcome", "Bool"])
}

@Test func wordDiffHandlesUTF8CharactersSafely() {
    let old = "let message = \"café old\""
    let new = "let message = \"café new\""
    let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)

    #expect(extract(old, spans: oldSpans) == ["old"])
    #expect(extract(new, spans: newSpans) == ["new"])
}

@Test func wordDiffSkipsCompletelyUnrelatedLines() {
    let (oldSpans, newSpans) = WordDiff.diffLines(old: "alpha beta gamma", new: "123 456 789")
    #expect(oldSpans.isEmpty)
    #expect(newSpans.isEmpty)
}

@Test func wordDiffGuardsHugeMinifiedLinesInO1() {
    let hugeOld = String(repeating: "a,", count: 2000) + "old"
    let hugeNew = String(repeating: "a,", count: 2000) + "new"
    let (oldSpans, newSpans) = WordDiff.diffLines(old: hugeOld, new: hugeNew)
    #expect(oldSpans.isEmpty)
    #expect(newSpans.isEmpty)
}

@Test func wordDiffPairsDeleteAddBlocksInTextDiff() {
    let rawDiff = """
    diff --git a/App.swift b/App.swift
    index 1111111..2222222 100644
    --- a/App.swift
    +++ b/App.swift
    @@ -1,3 +1,3 @@
     let keep = true
    -let value = 10
    -let title = "Old"
    +let value = 20
    +let title = "New"
    """
    let parsed = TextDiffCommand.parse(rawDiff)
    let diff = try! #require(parsed.textDiff)
    let spans = WordDiff.computeSpans(for: diff)

    let deletedLines = diff.lines.filter { $0.type == .deleted }
    let addedLines = diff.lines.filter { $0.type == .added }
    #expect(deletedLines.count == 2)
    #expect(addedLines.count == 2)

    #expect(extract(deletedLines[0].content, spans: spans[deletedLines[0].id] ?? []) == ["10"])
    #expect(extract(addedLines[0].content, spans: spans[addedLines[0].id] ?? []) == ["20"])
    #expect(extract(deletedLines[1].content, spans: spans[deletedLines[1].id] ?? []) == ["Old"])
    #expect(extract(addedLines[1].content, spans: spans[addedLines[1].id] ?? []) == ["New"])
}

// MARK: - SyntaxLexer Tests

@Test func syntaxLanguageDetectsAllSupportedExtensions() {
    #expect(SyntaxLanguage.detect(fileExtension: "swift") == .swift)
    #expect(SyntaxLanguage.detect(fileExtension: "ts") == .typescript)
    #expect(SyntaxLanguage.detect(fileExtension: "tsx") == .typescript)
    #expect(SyntaxLanguage.detect(fileExtension: "js") == .javascript)
    #expect(SyntaxLanguage.detect(fileExtension: "py") == .python)
    #expect(SyntaxLanguage.detect(fileExtension: "rs") == .rust)
    #expect(SyntaxLanguage.detect(fileExtension: "go") == .go)
    #expect(SyntaxLanguage.detect(fileExtension: "cpp") == .cLike)
    #expect(SyntaxLanguage.detect(fileExtension: "m") == .cLike)
    #expect(SyntaxLanguage.detect(fileExtension: "json") == .json)
    #expect(SyntaxLanguage.detect(fileExtension: "yaml") == .yaml)
    #expect(SyntaxLanguage.detect(fileExtension: "html") == .html)
    #expect(SyntaxLanguage.detect(fileExtension: "axaml") == .html)
    #expect(SyntaxLanguage.detect(fileExtension: "css") == .css)
    #expect(SyntaxLanguage.detect(fileExtension: "md") == .markdown)
    #expect(SyntaxLanguage.detect(fileExtension: "zsh") == .shell)
    #expect(SyntaxLanguage.detect(fileExtension: "sql") == .sql)
    #expect(SyntaxLanguage.detect(path: "Makefile") == .shell)
    #expect(SyntaxLanguage.detect(fileExtension: "unknown") == .plain)
}

@Test func syntaxLexerTokenizesSwiftWithAttributesCommentsStringsNumbersKeywordsAndTypes() {
    let source = """
    @MainActor
    struct Counter {
        // increment count
        let value: Int = 42
        let label = "hi \\"there\\""
    }
    """
    let tokens = SyntaxLexer.tokenize(source, language: .swift)
    #expect(slices(source, tokens: tokens, kind: .attribute) == ["@MainActor"])
    #expect(slices(source, tokens: tokens, kind: .keyword) == ["struct", "let", "let"])
    #expect(slices(source, tokens: tokens, kind: .type) == ["Counter", "Int"])
    #expect(slices(source, tokens: tokens, kind: .comment) == ["// increment count"])
    #expect(slices(source, tokens: tokens, kind: .number) == ["42"])
    #expect(slices(source, tokens: tokens, kind: .string) == ["\"hi \\\"there\\\"\""])
}

@Test func syntaxLexerTokenizesPythonRustGoTypeScriptAndCLike() {
    let py = "@dataclass\ndef run(x: int) -> str:\n    # note\n    return 'ok'\n"
    let pyTokens = SyntaxLexer.tokenize(py, language: .python)
    #expect(slices(py, tokens: pyTokens, kind: .attribute) == ["@dataclass"])
    #expect(slices(py, tokens: pyTokens, kind: .keyword) == ["def", "return"])
    #expect(slices(py, tokens: pyTokens, kind: .type) == ["int", "str"])
    #expect(slices(py, tokens: pyTokens, kind: .comment) == ["# note"])
    #expect(slices(py, tokens: pyTokens, kind: .string) == ["'ok'"])

    let rs = "#[derive(Debug)]\npub fn main() { let n: u32 = 7; }\n"
    let rsTokens = SyntaxLexer.tokenize(rs, language: .rust)
    #expect(slices(rs, tokens: rsTokens, kind: .attribute) == ["#[derive(Debug)]"])
    #expect(slices(rs, tokens: rsTokens, kind: .keyword) == ["pub", "fn", "let"])
    #expect(slices(rs, tokens: rsTokens, kind: .type) == ["u32"])
    #expect(slices(rs, tokens: rsTokens, kind: .number) == ["7"])

    let go = "package main\nfunc add(a int) string { return `raw` }\n"
    let goTokens = SyntaxLexer.tokenize(go, language: .go)
    #expect(slices(go, tokens: goTokens, kind: .keyword) == ["package", "func", "return"])
    #expect(slices(go, tokens: goTokens, kind: .type) == ["int", "string"])
    #expect(slices(go, tokens: goTokens, kind: .string) == ["`raw`"])

    let ts = "export interface User { id: number; }\n"
    let tsTokens = SyntaxLexer.tokenize(ts, language: .typescript)
    #expect(slices(ts, tokens: tsTokens, kind: .keyword) == ["export", "interface"])
    #expect(slices(ts, tokens: tsTokens, kind: .type) == ["User", "number"])

    let c = "#include <stdio.h>\nint main() { /* hi */ return 0; }\n"
    let cTokens = SyntaxLexer.tokenize(c, language: .cLike)
    #expect(slices(c, tokens: cTokens, kind: .attribute) == ["#include"])
    #expect(slices(c, tokens: cTokens, kind: .type) == ["int"])
    #expect(slices(c, tokens: cTokens, kind: .comment) == ["/* hi */"])
    #expect(slices(c, tokens: cTokens, kind: .keyword) == ["return"])
}

@Test func syntaxLexerTokenizesJSONYAMLHTMLCSSMarkdownShellAndSQL() {
    let json = "{\"name\": \"SourceGit\", \"stars\": 100, \"active\": true}"
    let jsonTokens = SyntaxLexer.tokenize(json, language: .json)
    #expect(slices(json, tokens: jsonTokens, kind: .attribute) == ["\"name\"", "\"stars\"", "\"active\""])
    #expect(slices(json, tokens: jsonTokens, kind: .string) == ["\"SourceGit\""])
    #expect(slices(json, tokens: jsonTokens, kind: .number) == ["100"])
    #expect(slices(json, tokens: jsonTokens, kind: .keyword) == ["true"])

    let yaml = "# config\nenabled: true\ncount: 3\n"
    let yamlTokens = SyntaxLexer.tokenize(yaml, language: .yaml)
    #expect(slices(yaml, tokens: yamlTokens, kind: .comment) == ["# config"])
    #expect(slices(yaml, tokens: yamlTokens, kind: .attribute) == ["enabled", "count"])
    #expect(slices(yaml, tokens: yamlTokens, kind: .keyword) == ["true"])
    #expect(slices(yaml, tokens: yamlTokens, kind: .number) == ["3"])

    let html = "<!-- note --><div class=\"card\">Hi</div>"
    let htmlTokens = SyntaxLexer.tokenize(html, language: .html)
    #expect(slices(html, tokens: htmlTokens, kind: .comment) == ["<!-- note -->"])
    #expect(slices(html, tokens: htmlTokens, kind: .keyword) == ["div", "div"])
    #expect(slices(html, tokens: htmlTokens, kind: .attribute) == ["class"])
    #expect(slices(html, tokens: htmlTokens, kind: .string) == ["\"card\""])

    let css = ".btn { color: #ff00aa; padding: 12px; }"
    let cssTokens = SyntaxLexer.tokenize(css, language: .css)
    #expect(slices(css, tokens: cssTokens, kind: .type) == [".btn"])
    #expect(slices(css, tokens: cssTokens, kind: .attribute) == ["color", "padding"])
    #expect(slices(css, tokens: cssTokens, kind: .number) == ["#ff00aa", "12px"])

    let md = "# Title\nUse `git status` now\n"
    let mdTokens = SyntaxLexer.tokenize(md, language: .markdown)
    #expect(slices(md, tokens: mdTokens, kind: .keyword) == ["# Title"])
    #expect(slices(md, tokens: mdTokens, kind: .string) == ["`git status`"])

    let sh = "#!/bin/zsh\nif [ -n \"$HOME\" ]; then echo $HOME; fi\n"
    let shTokens = SyntaxLexer.tokenize(sh, language: .shell)
    #expect(slices(sh, tokens: shTokens, kind: .comment) == ["#!/bin/zsh"])
    #expect(slices(sh, tokens: shTokens, kind: .keyword) == ["if", "then", "fi"])
    #expect(slices(sh, tokens: shTokens, kind: .attribute) == ["$HOME"])

    let sql = "-- query\nSELECT id FROM users WHERE active = true AND name = 'Ada';\n"
    let sqlTokens = SyntaxLexer.tokenize(sql, language: .sql)
    #expect(slices(sql, tokens: sqlTokens, kind: .comment) == ["-- query"])
    #expect(slices(sql, tokens: sqlTokens, kind: .keyword) == ["SELECT", "FROM", "WHERE", "true", "AND"])
    #expect(slices(sql, tokens: sqlTokens, kind: .string) == ["'Ada'"])
}

@Test func syntaxLexerRespectsMaxBytesGuard() {
    let huge = String(repeating: "let x = 1\n", count: 500)
    #expect(SyntaxLexer.tokenize(huge, language: .swift, maxBytes: 100).isEmpty)
}

// MARK: - Helpers

private func extract(_ text: String, spans: [InlineChangeSpan]) -> [String] {
    let utf8 = text.utf8
    return spans.map { span in
        let start = utf8.index(utf8.startIndex, offsetBy: span.start)
        let end = utf8.index(utf8.startIndex, offsetBy: span.end)
        return String(text[start..<end])
    }
}

private func slices(_ text: String, tokens: [SyntaxToken], kind: SyntaxTokenKind) -> [String] {
    let utf8 = text.utf8
    return tokens.filter { $0.kind == kind }.map { token in
        let start = utf8.index(utf8.startIndex, offsetBy: token.start)
        let end = utf8.index(utf8.startIndex, offsetBy: token.end)
        return String(text[start..<end])
    }
}
