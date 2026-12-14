import Foundation
import Testing
@testable import GitCore

@Test func initMakesRepositoryWithEmptyHistoryAndRootProbeFindsIt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-init-\(UUID().uuidString)")
    let sub = dir.appendingPathComponent("a/b")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    if case .success = await InitCommand.repositoryRoot(of: dir) {
        Issue.record("plain folder must not report a repository root")
    }
    #expect(InitCommand.args == ["init", "-q"])
    try await InitCommand.initialize(at: dir)

    // A subfolder resolves to the work-tree root, like C# opening a nested path.
    let root = try await InitCommand.repositoryRoot(of: sub).get()
    #expect(root.resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path)
    let log = try await Git.runCapture(["log", "--oneline"], in: dir)
    #expect(log.stdout.isEmpty)
}
