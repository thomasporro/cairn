import Foundation
import Testing
@testable import GitCore

/// A damaged file counts as empty, and the next save overwrites it: the damaged one must survive as `.corrupt`.
@Test func damagedFilesAreKept() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-damaged-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    func check(_ name: String, saveAfterLoad: (URL) throws -> Void) throws {
        let file = dir.appendingPathComponent(name)
        let damaged = Data("[{\"path\": \"/repos/a\"".utf8)
        try damaged.write(to: file)
        try saveAfterLoad(file)
        #expect(try Data(contentsOf: file) != damaged, "\(name) was not saved")
        #expect(try Data(contentsOf: file.appendingPathExtension("corrupt")) == damaged, "\(name)")
    }

    try check("recent.json") { try RecentRepositoryStore(fileURL: $0).recordOpen(dir) }
    try check("recent.groups.json") { _ in
        let store = RecentRepositoryStore(fileURL: dir.appendingPathComponent("recent.json"))
        try store.saveGroups(store.loadGroups() + ["Work"])
    }
    try check("accounts.json") {
        let store = HostingAccountStore(fileURL: $0)
        try store.saveAccounts(store.loadAccounts())
    }
    try check("preferences.json") {
        let store = PreferencesStore(fileURL: $0)
        try store.save(store.load())
    }
    try check("ui-states.json") { try RepoUIStateStore(fileURL: $0).save(RepoUIState(), for: "/repos/a") }
}

@Test func aMissingFileLeavesNoCopy() {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-missing-\(UUID().uuidString).json")
    #expect(RecentRepositoryStore(fileURL: file).load().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("corrupt").path))
}
