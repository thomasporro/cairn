import Foundation
import Testing
@testable import GitCore

@Test func bisectArgsMatchCSharp() {
    #expect(BisectCommand.args("start") == ["bisect", "start"])
    #expect(BisectCommand.args("good") == ["bisect", "good"])
    #expect(BisectCommand.args("bad", revision: "abc1234") == ["bisect", "bad", "abc1234"])
    #expect(BisectCommand.args("skip") == ["bisect", "skip"])
    #expect(BisectCommand.args("reset") == ["bisect", "reset"])
}

@Test func bisectFindsFirstBadCommitAndResets() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SourceGit-bisect-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    var shas: [String] = []
    for i in 1...4 {
        try "step \(i)\n".write(to: dir.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        _ = try await Git.run(["add", "file.txt"], in: dir)
        _ = try await Git.run(["commit", "-m", "Commit \(i)"], in: dir)
        let sha = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        shas.append(sha)
    }

    #expect(BisectCommand.detect(in: dir) == nil)

    _ = try await BisectCommand.start(in: dir)
    #expect(BisectCommand.detect(in: dir)?.startRef == "main")

    _ = try await BisectCommand.markBad(shas[3], in: dir)
    let firstOut = try await BisectCommand.markGood(shas[0], in: dir)
    #expect(!firstOut.isEmpty)

    // Mark current midpoint bad until git bisect identifies the first bad commit
    var lastOut = firstOut
    for _ in 0..<4 {
        if lastOut.contains("is the first") { break }
        let content = try String(contentsOf: dir.appendingPathComponent("file.txt"), encoding: .utf8)
        if content.contains("step 3") || content.contains("step 4") {
            lastOut = try await BisectCommand.markBad(in: dir)
        } else {
            lastOut = try await BisectCommand.markGood(in: dir)
        }
    }
    #expect(lastOut.contains(shas[2]))
    #expect(lastOut.contains("is the first"))

    _ = try await BisectCommand.reset(in: dir)
    #expect(BisectCommand.detect(in: dir) == nil)
}
