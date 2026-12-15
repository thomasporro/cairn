import Foundation
import Testing
@testable import GitCore

@Test func gitIgnoreTargetsIncludeRootSubfolderAndLocalExclude() {
    let repo = URL(fileURLWithPath: "/tmp/demo-repo", isDirectory: true)
    let nested = GitIgnoreHelper.supportedTargets(repo: repo, pattern: "Sources/Generated/output.log")
    #expect(nested.map(\.displayName) == [".gitignore", "Sources/Generated/.gitignore", ".git/info/exclude"])
    #expect(nested[0].pattern == "Sources/Generated/output.log")
    #expect(nested[1].pattern == "output.log")
    #expect(nested[2].isLocalOnly)

    let rootOnly = GitIgnoreHelper.supportedTargets(repo: repo, pattern: "NOTES.md")
    #expect(rootOnly.map(\.displayName) == [".gitignore", ".git/info/exclude"])
}

@Test func gitIgnoreAppendWritesNewAndExistingFilesCleanly() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SourceGit-ignore-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let ignoreFile = dir.appendingPathComponent("sub/.gitignore")
    try GitIgnoreHelper.append(pattern: "*.tmp", to: ignoreFile)
    #expect(try String(contentsOf: ignoreFile, encoding: .utf8) == "*.tmp\n")

    // Without trailing newline
    try "build/".write(to: ignoreFile, atomically: true, encoding: .utf8)
    try GitIgnoreHelper.append(pattern: "*.log", to: ignoreFile)
    #expect(try String(contentsOf: ignoreFile, encoding: .utf8) == "build/\n*.log\n")
}

@Test func assumeUnchangedArgsParserAndGitIntegration() async throws {
    #expect(AssumeUnchangedCommand.updateArgs(path: "a.txt", assumeUnchanged: true) == ["update-index", "--assume-unchanged", "--", "a.txt"])
    #expect(AssumeUnchangedCommand.updateArgs(path: "a.txt", assumeUnchanged: false) == ["update-index", "--no-assume-unchanged", "--", "a.txt"])
    #expect(AssumeUnchangedCommand.parseList("H tracked.txt\nh hidden.txt\nH dir/file.swift\n") == ["hidden.txt"])

    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SourceGit-assume-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    try "hello\n".write(to: dir.appendingPathComponent("config.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "config.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Init"], in: dir)

    try await AssumeUnchangedCommand.setAssumeUnchanged("config.txt", enabled: true, in: dir)
    #expect(try await AssumeUnchangedCommand.list(in: dir) == ["config.txt"])

    try await AssumeUnchangedCommand.setAssumeUnchanged("config.txt", enabled: false, in: dir)
    #expect(try await AssumeUnchangedCommand.list(in: dir).isEmpty)
}
