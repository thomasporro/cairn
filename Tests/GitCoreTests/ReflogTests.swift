import Foundation
import GitCore
import Testing

@Test func reflogArgsUseUnitSeparatorFormat() {
    let args = ReflogCommand.args(ref: "HEAD", maxCount: 50)
    #expect(args == [
        "reflog",
        "show",
        "--max-count=50",
        "--format=%H%x1f%h%x1f%gd%x1f%gs%x1f%s%x1f%an%x1f%at",
        "HEAD",
    ])
}

@Test func reflogParserReadsStructuredEntriesAndSplitsAction() {
    let sep = "\u{1F}"
    let raw = [
        ["a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2", "a1b2c3d", "HEAD@{0}", "commit: Add reflog browser", "Add reflog browser", "Alex Rivera", "1730000000"].joined(separator: sep),
        ["1111111222222233333334444444555555566666", "1111111", "HEAD@{1}", "checkout: moving from feature/x to main", "Previous commit", "Sam Chen", "1729990000"].joined(separator: sep),
        ["9999999888888877777776666666555555544444", "9999999", "HEAD@{2}", "reset: moving to HEAD~1", "Old tip", "Alex Rivera", "1729980000"].joined(separator: sep),
    ].joined(separator: "\n")

    let entries = ReflogCommand.parse(raw)
    #expect(entries.count == 3)

    #expect(entries[0].shortSHA == "a1b2c3d")
    #expect(entries[0].selector == "HEAD@{0}")
    #expect(entries[0].action == "commit")
    #expect(entries[0].message == "Add reflog browser")
    #expect(entries[0].commitSubject == "Add reflog browser")
    #expect(entries[0].authorName == "Alex Rivera")
    #expect(entries[0].authorDate == Date(timeIntervalSince1970: 1_730_000_000))

    #expect(entries[1].action == "checkout")
    #expect(entries[1].message == "moving from feature/x to main")

    #expect(entries[2].action == "reset")
    #expect(ReflogCommand.filter(entries, query: "checkout").count == 1)
    #expect(ReflogCommand.filter(entries, query: "HEAD@{2}").map(\.shortSHA) == ["9999999"])
    #expect(ReflogCommand.filter(entries, query: "sam").map(\.shortSHA) == ["1111111"])
}

@Test func reflogLoadsRealRepositoryAndRecoversResetCommit() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sg-reflog-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    let file = dir.appendingPathComponent("file.txt")
    try "v1\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "file.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "First commit"], in: dir)

    try "v2\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "file.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Lost commit"], in: dir)
    let lostSHA = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

    // Hard reset back to first commit so "Lost commit" only lives in reflog
    _ = try await Git.run(["reset", "--hard", "HEAD~1"], in: dir)

    let entries = try await ReflogCommand.load(in: dir)
    #expect(entries.count >= 3)
    #expect(entries[0].selector == "HEAD@{0}")
    #expect(entries[0].action == "reset")
    #expect(entries.contains { $0.sha == lostSHA && $0.commitSubject == "Lost commit" })

    // Verify detached checkout recovery works on the lost SHA
    try await CheckoutCommand.checkoutDetached(lostSHA, in: dir)
    let current = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(current == lostSHA)
}
