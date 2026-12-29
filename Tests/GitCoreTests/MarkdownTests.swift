import Foundation
import Testing
@testable import GitCore

@Suite("Markdown")
struct MarkdownTests {
    private let context = GitHostingService.hostingContext(for: "https://github.com/contoso/app")!

    /// "2. text" with two spaces for each list around it and ">" for each quote.
    private func outline(_ blocks: [MarkdownBlock]) -> [String] {
        blocks.map { block in
            let marker = switch block.marker {
            case .bullet: "- "
            case .number(let number): "\(number). "
            case .task(let isDone): isDone ? "[x] " : "[ ] "
            case nil: ""
            }
            let text = switch block.kind {
            case .paragraph: block.plainText
            case .heading(let level): "h\(level) \(block.plainText)"
            case .code(let language): "\(language)|\(block.plainText)"
            case .table(let rows): rows.map { $0.map { String($0.characters) }.joined(separator: ",") }.joined(separator: ";")
            case .image(let url, let alt): "image \(alt) \(url)"
            case .rule: "rule"
            }
            return String(repeating: ">", count: block.quotes) + String(repeating: "  ", count: block.depth) + marker + text
        }
    }

    @Test func readsTheBlocksPeopleUse() {
        let blocks = Markdown.blocks("""
        # Title
        One
        two **bold**

        - [ ] todo
        - [x] done
          - nested

            more
        2. second

        > quote

        ```swift
        let a = 1
        ```

        | A | B |
        |---|---|
        | 1 |   |

        ---
        """)
        #expect(outline(blocks) == [
            "h1 Title", "One\ntwo bold", "  [ ] todo", "  [x] done", "    - nested", "    more", "  2. second", ">quote", "swift|let a = 1", "A,B;1,", "rule",
        ])
        #expect(blocks[1].text.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
        #expect(blocks.map(\.id) == Array(blocks.indices))
    }

    @Test func leavesOutHTMLAndTakesPicturesOutOfTheText() {
        let blocks = Markdown.blocks("""
        <!-- Please fill
        this in -->

        <details><summary>More</summary>

        a<br>b <b>c</b> ![shot](https://github.com/a.png) after

        </details>

        <img alt="wide" width="10" src="https://github.com/b.png">
        """)
        #expect(outline(blocks) == ["More", "a\nb c ", "image shot https://github.com/a.png", " after", "image wide https://github.com/b.png"])
    }

    @Test func noPictureIsLost() {
        let blocks = Markdown.blocks("""
        <img src="https://github.com/1.png"><img src="https://github.com/2.png"> and ![](https://github.com/3.png)

        | Before | After |
        |---|---|
        | ![old](https://github.com/4.png) | <img src="https://github.com/5.png"> |
        """)
        #expect(outline(blocks) == [
            "image  https://github.com/1.png", "image  https://github.com/2.png", " and ", "image  https://github.com/3.png", "Before,After;old,5.png",
        ])
        guard case .table(let rows) = blocks.last?.kind else { Issue.record("no table"); return }
        #expect(rows[1].flatMap { $0.runs.compactMap(\.link?.lastPathComponent) } == ["4.png", "5.png"])
    }

    @Test func linksWhatTheHostLinks() {
        let sha = "0123456789abcdef0123456789abcdef01234567"
        let own = [IssueTrackerRule(name: "jira", regexString: #"\b(APP-\d+)\b"#, urlTemplate: "https://jira.example.com/$1")]
        let blocks = Markdown.blocks(
            "@alice #45 contoso/web#6 \(sha) a1b2c3d APP-7 `#1` me@example.com 20260102 defaced @org/team [no](file:///etc/passwd) [x](cairn-commit:a1b2c3d)",
            links: Markdown.links(for: context, own: own)
        )
        let links = blocks[0].text.runs.compactMap(\.link).map(\.absoluteString)
        #expect(links == [
            "https://github.com/alice", "https://github.com/contoso/app/issues/45", "https://github.com/contoso/web/issues/6", "cairn-commit:\(sha)",
            "cairn-commit:a1b2c3d", "https://jira.example.com/APP-7", "mailto:me@example.com",
        ])
        #expect(Markdown.commit(in: URL(string: "cairn-commit:a1b2c3d")!) == "a1b2c3d" && Markdown.commit(in: context.webURL) == nil)
    }

    @Test func picturesLoadOnlyFromTheHost() {
        func loads(_ url: String) -> Bool { Markdown.loadsImage(URL(string: url)!, on: context) }
        #expect(loads("https://github.com/user-attachments/assets/1") && loads("https://private-user-images.githubusercontent.com/1.png"))
        #expect(!loads("http://github.com/1.png") && !loads("https://example.com/1.png") && !loads("https://evilgithubusercontent.com/1.png") && !loads("https://github.com:8443/1.png"))
    }

    @Test func fencesNameLanguages() {
        #expect(["python", "py", "Swift", "js {1}", "", "what"].map(SyntaxLanguage.detect(fence:)) == [.python, .python, .swift, .javascript, .plain, .plain])
    }
}
