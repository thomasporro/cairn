import Foundation
import Testing
@testable import GitCore

@Test func settingsBackupCopiesTheJSONFilesOnly() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "cairn-backup-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder.appending(path: "Snapshots"), withIntermediateDirectories: true)
    try Data("old".utf8).write(to: folder.appending(path: "preferences.json"))

    let backup = try SettingsBackup.make(of: folder)
    try Data("new".utf8).write(to: folder.appending(path: "preferences.json"))

    #expect(try FileManager.default.contentsOfDirectory(atPath: backup.path) == ["preferences.json"])
    #expect(try Data(contentsOf: backup.appending(path: "preferences.json")) == Data("old".utf8))
}
