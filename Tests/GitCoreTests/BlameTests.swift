import Foundation
import Testing
@testable import GitCore

@Test func blameArgsMatchCSharp() {
    #expect(Blame.args(file: "a b.txt", revision: "HEAD") == ["blame", "-f", "-t", "HEAD", "--", "a b.txt"])
    #expect(Blame.args(file: "x", revision: "abc", ignoreWhitespace: true) == ["blame", "-f", "-t", "-w", "abc", "--", "x"])
}

@Test func blamePorcelainParserGroupsAndUnifiesBoundarySHAs() {
    let output = [
        "^1a2b3c4 src/a.txt (Alex Rivera 1700000000 +0100 1) first",
        "^1a2b3c4 src/a.txt (Alex Rivera 1700000000 +0100 2) ",
        "9f8e7d6c old/a.txt (Sam Lee    1700000500 -0700 3) third (with parens)",
        "1a2b3c4d src/a.txt (Alex Rivera 1700000000 +0100 4) fourth",
    ].joined(separator: "\n")
    let data = Blame.parse(output)
    #expect(!data.isBinary)
    #expect(data.lines.map(\.sha) == ["1a2b3c4", "1a2b3c4", "9f8e7d6", "1a2b3c4"])
    #expect(data.lines.map(\.isFirstInGroup) == [true, false, true, true])
    #expect(data.lines.map(\.content) == ["first", "", "third (with parens)", "fourth"])
    #expect(data.lines[2].file == "old/a.txt")
    #expect(data.lines[2].author == "Sam Lee   ")
    #expect(data.lines[2].timestamp == 1_700_000_500)
    #expect(data.lines.map(\.id) == [1, 2, 3, 4])
    #expect(Blame.parse("abc file (x 1 +0000 1) a\0b").isBinary)
}

@Test func blameReadsRealRepository() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-blame-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "First Author"], in: repo)
    _ = try await Git.run(["config", "user.email", "a@example.com"], in: repo)
    try "one\ntwo\n".write(to: repo.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c1"], in: repo)
    _ = try await Git.run(["config", "user.name", "Second Author"], in: repo)
    try "one\nTWO\nthree\n".write(to: repo.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "c2"], in: repo)

    let data = try await Blame.load(file: "f.txt", in: repo)
    #expect(data.lines.map(\.content) == ["one", "TWO", "three"])
    #expect(data.lines.map { $0.author.trimmingCharacters(in: .whitespaces) } == ["First Author", "Second Author", "Second Author"])
    #expect(data.lines.map(\.isFirstInGroup) == [true, true, false])
    let head = try await Git.run(["rev-parse", "HEAD"], in: repo)
    #expect(head.hasPrefix(data.lines[1].sha))
}
