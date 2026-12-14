import Foundation
import Testing
@testable import GitCore

@Test func openTabsRestoreAfterRestart() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-tabs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("open-tabs.json")

    let saved = TabSession(paths: ["/tmp/a", nil, "/tmp/b"], activeIndex: 2)
    try TabSessionStore(fileURL: file).save(saved)

    // New store instance simulates restart.
    #expect(TabSessionStore(fileURL: file).load() == saved)
}

@Test func tabSessionDefaultsToOneWelcomeTab() {
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).json")
    #expect(TabSessionStore(fileURL: missing).load() == TabSession(paths: [nil], activeIndex: 0))
    #expect(TabSession(paths: [], activeIndex: 5) == TabSession(paths: [nil], activeIndex: 0))
    #expect(TabSession(paths: ["/a", "/b"], activeIndex: 9).activeIndex == 1)
}
