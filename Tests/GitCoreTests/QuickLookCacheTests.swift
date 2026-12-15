import Foundation
import Testing
@testable import GitCore

@Test func quickLookCacheMaterializesPreservingFilenameExtensionAndCleansUp() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-ql-test-\(UUID().uuidString)")
    let cache = QuickLookCache(baseDirectory: base)
    defer { cache.cleanup() }

    let mdData = Data("# Hello\n".utf8)
    let firstURL = try cache.materialize(revision: "abc1234", path: "docs/README.md", data: mdData)
    #expect(firstURL.lastPathComponent == "README.md")
    #expect(firstURL.pathExtension == "md")
    #expect(try Data(contentsOf: firstURL) == mdData)

    // Same basename in a different directory or revision gets a distinct bucket without collision.
    let secondData = Data("# Nested\n".utf8)
    let secondURL = try cache.materialize(revision: "def5678", path: "sub/README.md", data: secondData)
    #expect(secondURL.lastPathComponent == "README.md")
    #expect(secondURL.path != firstURL.path)
    #expect(try Data(contentsOf: firstURL) == mdData)
    #expect(try Data(contentsOf: secondURL) == secondData)

    cache.cleanup()
    #expect(!FileManager.default.fileExists(atPath: base.path))
}

@Test func quickLookCacheMaterializesRealGitBlobAtRevision() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-ql-repo-\(UUID().uuidString)")
    let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-ql-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("Sources"), withIntermediateDirectories: true)
    let cache = QuickLookCache(baseDirectory: cacheDir)
    defer {
        try? FileManager.default.removeItem(at: repo)
        cache.cleanup()
    }

    try await InitCommand.initialize(at: repo)
    _ = try await Git.run(["config", "user.name", "Test"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)

    let sourceFile = repo.appendingPathComponent("Sources/Sample.swift")
    try Data("let value = 42\n".utf8).write(to: sourceFile)
    _ = try await Git.run(["add", "."], in: repo)
    _ = try await Git.run(["commit", "-m", "Initial"], in: repo)

    let materialized = try await cache.materialize(revision: "HEAD", path: "Sources/Sample.swift", in: repo)
    #expect(materialized.lastPathComponent == "Sample.swift")
    #expect(try String(contentsOf: materialized, encoding: .utf8) == "let value = 42\n")
}
