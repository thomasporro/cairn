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
