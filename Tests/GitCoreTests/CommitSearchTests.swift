import Foundation
import Testing
@testable import GitCore

@Test func commitSearchArgsMatchCSharpForEachMode() {
    let msgArgs = CommitSearch.args(query: "fix parser", mode: .message, onlyCurrentBranch: false)
    #expect(msgArgs.contains("--branches"))
    #expect(msgArgs.contains("--remotes"))
    #expect(msgArgs.contains("--grep=fix"))
    #expect(msgArgs.contains("--grep=parser"))
    #expect(msgArgs.contains("--all-match"))
    #expect(msgArgs.contains("-i"))

    let authorArgs = CommitSearch.args(query: "Alex", mode: .author, onlyCurrentBranch: true)
    #expect(!authorArgs.contains("--branches"))
    #expect(authorArgs.contains("--author=Alex"))
    #expect(authorArgs.contains("-i"))

    let pathArgs = CommitSearch.args(query: "Sources/App.swift", mode: .path, onlyCurrentBranch: false)
    #expect(pathArgs.suffix(2) == ["--", "Sources/App.swift"])

    let contentArgs = CommitSearch.args(query: "CommitGraph", mode: .content, onlyCurrentBranch: false)
    #expect(contentArgs.contains("-GCommitGraph"))

    let shaArgs = CommitSearch.args(query: "abc123", mode: .sha, onlyCurrentBranch: false)
    #expect(shaArgs == CommitDetailCommand.singleCommitArgs(for: "abc123"))
}

@Test func commitSearchFindsCommitsByMessageAuthorSHAAndPath() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-search-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Alice"], in: repo)
    _ = try await Git.run(["config", "user.email", "alice@example.com"], in: repo)

    try "hello world\n".write(to: repo.appendingPathComponent("alpha.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Add alpha feature"], in: repo)
    let firstSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    _ = try await Git.run(["config", "user.name", "Bob"], in: repo)
    try "beta\n".write(to: repo.appendingPathComponent("beta.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "Refactor beta widget"], in: repo)

    let byMsg = try await CommitSearch.search(query: "alpha", mode: .message, onlyCurrentBranch: false, in: repo)
    #expect(byMsg.map(\.sha) == [firstSHA])

    let byAuthor = try await CommitSearch.search(query: "Bob", mode: .author, onlyCurrentBranch: false, in: repo)
    #expect(byAuthor.count == 1)
    #expect(byAuthor.first?.author == "Bob")

    let byPath = try await CommitSearch.search(query: "alpha.txt", mode: .path, onlyCurrentBranch: false, in: repo)
    #expect(byPath.map(\.sha) == [firstSHA])

    let bySHA = try await CommitSearch.search(query: String(firstSHA.prefix(8)), mode: .sha, onlyCurrentBranch: false, in: repo)
    #expect(bySHA.map(\.sha) == [firstSHA])
}

@Test func commitSearchMarksMergedResultsAndSuggests() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-merged-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("docs"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    func commit(_ subject: String, by name: String, _ email: String, file: String) async throws {
        try subject.write(to: repo.appendingPathComponent(file), atomically: true, encoding: .utf8)
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["-c", "user.name=\(name)", "-c", "user.email=\(email)", "commit", "-m", subject], in: repo)
    }
    func merged(_ query: String, _ mode: CommitSearchMode, currentOnly: Bool = false) async throws -> [String: Bool] {
        let found = try await CommitSearch.search(query: query, mode: mode, onlyCurrentBranch: currentOnly, in: repo)
        return Dictionary(uniqueKeysWithValues: found.map { ($0.subject, $0.isMerged) })
    }

    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    try await commit("work one", by: "Ann Lee", "ann@one.example", file: "docs/perché notes.txt")
    _ = try await Git.run(["checkout", "-b", "side"], in: repo)
    try await commit("work side", by: "Ann Lee", "ann@two.example", file: "side.txt")
    let side = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    _ = try await Git.run(["checkout", "main"], in: repo)
    try await commit("work two", by: "Bo", "bo@example.com", file: "notes.txt")
    let first = try await Git.run(["rev-parse", "HEAD~1"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    #expect(try await merged("work", .message) == ["work one": true, "work side": false, "work two": true])
    #expect(try await merged("work", .message, currentOnly: true) == ["work one": true, "work two": true])
    #expect(try await merged(first, .sha) == ["work one": true])
    #expect(try await merged(side, .sha) == ["work side": false])

    func suggest(_ query: String, _ mode: CommitSearchMode) async -> [String] {
        await CommitSearch.suggestions(for: query, mode: mode, in: repo).map(\.query)
    }
    #expect(await suggest("a", .author).isEmpty)
    #expect(await Set(suggest("ANN", .author)) == ["Ann Lee <ann@one.example>", "Ann Lee <ann@two.example>"])
    #expect(await suggest("example.com", .author) == ["Bo <bo@example.com>"])
    #expect(await suggest("no", .path).isEmpty)
    #expect(await suggest("notes", .path) == ["docs/perché notes.txt", "notes.txt"])
    #expect(await suggest("side", .path).isEmpty)
    #expect(await suggest("notes.txt", .path) == ["docs/perché notes.txt"])
    #expect(await suggest("notes", .message).isEmpty)

    // A picked suggestion finds that one person's commits and that one file's commits.
    #expect(try await merged("Ann Lee <ann@two.example>", .author) == ["work side": false])
    #expect(try await merged("docs/perché notes.txt", .path) == ["work one": true])
}

@Test func authorsWithoutNameAreSuggestedByEmail() {
    let authors = CommitSearch.parseAuthors("A\0a@x\n\0b@x\nA\0a@x\n\0\n")
    #expect(authors.map(\.query) == ["A <a@x>", "b@x"])
}
