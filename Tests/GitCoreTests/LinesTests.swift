import Foundation
import Testing
@testable import GitCore

@Test func gitLinesSplitsCRLF() {
    #expect("a\r\nb\n\r\nc".gitLines() == ["a", "b", "c"])
    #expect("a\r\n\r\nb\n".gitLines(omittingEmpty: false) == ["a", "", "b", ""])
}

@Test func cQuotedPathsAreDecoded() {
    #expect("plain.txt".cUnquoted == "plain.txt")
    #expect(#""say \"hi\".txt""#.cUnquoted == #"say "hi".txt"#)
    #expect(#""tab\there\\n \303\251.txt""#.cUnquoted == "tab\there\\n é.txt")
    #expect(LocalChanges.parse(#"?? "a\tb.txt""#).map(\.path) == ["a\tb.txt"])
}

@Test func crlfOutputKeepsItsMeaning() {
    let conflict = "diff --cc a.txt\n++<<<<<<< HEAD\r\n +a\r\n++=======\r\n+ b\r\n++>>>>>>> x\r\n"
    #expect(ConflictCommand.parseFileState(conflict) == .unmergedText)

    let blame = Blame.parse("""
    1a2b3c4d a (1).txt (Bob (Corp) 1700000000 +0100 1) call(1 2 3) x\r
    1a2b3c4d a (1).txt (Bob (Corp) 1700000000 +0100 2) two\r
    """, file: "a (1).txt")
    #expect(blame.lines.map(\.content) == ["call(1 2 3) x", "two"])
    #expect(blame.lines.map(\.file) == ["a (1).txt", "a (1).txt"])
    #expect(blame.lines[0].author == "Bob (Corp)")
}
