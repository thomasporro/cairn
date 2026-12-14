import Foundation
import Testing
@testable import GitCore

@Test func defaultRecentStoreUsesApplicationSupport() {
    let url = RecentRepositoryStore.defaultFileURL
    #expect(url.path.contains("Application Support"))
    #expect(url.pathComponents.contains("SourceGit"))
}

@Test func openedRepoPathsSurviveRestart() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-recent-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let repoA = tempDir.appendingPathComponent("repo-a", isDirectory: true)
    let repoB = tempDir.appendingPathComponent("repo-b", isDirectory: true)
    try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: repoB, withIntermediateDirectories: true)

    let storeFile = tempDir.appendingPathComponent("recent.json")
    let store1 = RecentRepositoryStore(fileURL: storeFile)
    try store1.recordOpen(repoA)
    try store1.recordOpen(repoB)
    try store1.recordOpen(repoA) // re-opening moves to front without duplicating

    // New instance simulates restart.
    let store2 = RecentRepositoryStore(fileURL: storeFile)
    let loaded = store2.load()
    #expect(loaded.map(\.path) == [repoA.standardizedFileURL.path, repoB.standardizedFileURL.path])
    #expect(loaded.map(\.name) == ["repo-a", "repo-b"])
    #expect(loaded.map(\.exists) == [true, true])
}

@Test func missingPathIsKeptAndReportedAsMissing() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-missing-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let repo = tempDir.appendingPathComponent("vanished-repo", isDirectory: true)
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)

    let storeFile = tempDir.appendingPathComponent("recent.json")
    let store = RecentRepositoryStore(fileURL: storeFile)
    try store.recordOpen(repo)

    // Delete the repo folder after recording it.
    try FileManager.default.removeItem(at: repo)

    let reloaded = RecentRepositoryStore(fileURL: storeFile).load()
    #expect(reloaded.count == 1)
    #expect(reloaded[0].path == repo.standardizedFileURL.path)
    #expect(reloaded[0].exists == false)

    // Explicit removal removes it.
    let afterRemove = try store.remove(path: repo.path)
    #expect(afterRemove.isEmpty)
}
