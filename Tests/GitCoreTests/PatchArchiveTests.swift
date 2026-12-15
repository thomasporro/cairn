import Foundation
import Testing
@testable import GitCore

@Test func patchAndArchiveArgsMatchCSharp() {
    let patchURL = URL(fileURLWithPath: "/tmp/fix.patch")
    let zipURL = URL(fileURLWithPath: "/tmp/release.zip")

    #expect(PatchArchiveCommand.applyArgs(file: patchURL, ignoreWhitespace: true, whitespaceMode: .fix)
        == ["apply", "--ignore-whitespace", "/tmp/fix.patch"])
    #expect(PatchArchiveCommand.applyArgs(file: patchURL, ignoreWhitespace: false, whitespaceMode: .warn)
        == ["apply", "--whitespace=warn", "/tmp/fix.patch"])
    #expect(PatchArchiveCommand.formatPatchArgs(commit: "abc1234", saveTo: patchURL)
        == ["format-patch", "abc1234", "-1", "--output=/tmp/fix.patch"])
    #expect(PatchArchiveCommand.archiveArgs(revision: "v1.0", saveTo: zipURL)
        == ["archive", "--format=zip", "--verbose", "--output=/tmp/release.zip", "v1.0"])
}

@Test func formatPatchApplyPatchSaveLocalPatchAndArchiveWorkEndToEnd() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SourceGit-patch-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    let fileURL = dir.appendingPathComponent("hello.txt")
    try "line 1\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "hello.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Initial"], in: dir)
    let baseSHA = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

    try "line 1\nline 2\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "hello.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Add line 2"], in: dir)
    let secondSHA = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

    // 1. Format patch from second commit
    let patchFile = dir.appendingPathComponent("second.patch")
    try await PatchArchiveCommand.formatPatch(commit: secondSHA, saveTo: patchFile, in: dir)
    let patchContent = try String(contentsOf: patchFile, encoding: .utf8)
    #expect(patchContent.contains("+line 2"))

    // 2. Archive HEAD as zip
    let zipFile = dir.appendingPathComponent("repo.zip")
    try await PatchArchiveCommand.archive(revision: "HEAD", saveTo: zipFile, in: dir)
    let zipData = try Data(contentsOf: zipFile)
    #expect(zipData.count > 20)
    #expect(zipData.prefix(2) == Data([0x50, 0x4B])) // PK zip magic

    // 3. Reset to baseSHA and apply patch
    _ = try await Git.run(["reset", "--hard", baseSHA], in: dir)
    try await PatchArchiveCommand.applyPatch(file: patchFile, ignoreWhitespace: false, whitespaceMode: .nowarn, in: dir)
    let applied = try String(contentsOf: fileURL, encoding: .utf8)
    #expect(applied == "line 1\nline 2\n")

    // 4. Save local changes as patch
    let localPatch = dir.appendingPathComponent("local.patch")
    let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
        .filter { $0.path == "hello.txt" }
    try await PatchArchiveCommand.saveLocalChangesAsPatch(changes, isStaged: false, saveTo: localPatch, in: dir)
    let localPatchText = try String(contentsOf: localPatch, encoding: .utf8)
    #expect(localPatchText.contains("+line 2"))
}
