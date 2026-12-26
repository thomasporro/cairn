import Foundation
import Testing
@testable import GitCore

@Test func preferencesPersistAcrossRestarts() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("prefs-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var prefs = AppPreferences()
    prefs.theme = .dark
    prefs.editorFontSize = 15
    prefs.defaultCloneDir = "/tmp/clones"
    prefs.terminal = "Ghostty"
    prefs.editor = "Zed"
    prefs.mergeToolCommand = "opendiff"
    prefs.showsAvatars = false
    try PreferencesStore(fileURL: file).save(prefs)
    #expect(PreferencesStore(fileURL: file).load() == prefs)
}

@Test func preferencesKeepDefaultsForMissingKeys() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("prefs-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data(#"{"theme":"light","editor":"Zed","unknown":1}"#.utf8).write(to: file)
    let prefs = PreferencesStore(fileURL: file).load()
    #expect(prefs.theme == .light && prefs.editor == "Zed" && prefs.terminal == "Terminal" && prefs.editorFontSize == 13)
    #expect(prefs.showsAvatars)
}

@Test func globalGitConfigWritesToGivenFile() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("gitconfig-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    try await GitConfig.set("user.name", "Ada Lovelace", globalFile: file)
    try await GitConfig.set("user.email", "ada@example.com", globalFile: file)
    #expect(await GitConfig.get("user.name", globalFile: file) == "Ada Lovelace")
    #expect(try String(contentsOf: file, encoding: .utf8).contains("email = ada@example.com"))
    try await GitConfig.set("user.email", "", globalFile: file)
    try await GitConfig.set("user.email", "", globalFile: file) // unsetting twice is fine
    #expect(await GitConfig.get("user.email", globalFile: file) == "")
}

@Test func unknownBackgroundFetchIntervalFallsBackToDefault() throws {
    let prefs = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"backgroundFetch":"off","backgroundFetchMinutes":0}"#.utf8))
    #expect(prefs.backgroundFetch == .off && prefs.backgroundFetchMinutes == 10)
}

@Test func zoomStepsStopAtBothEndsAndDropUnknownValues() throws {
    #expect(AppPreferences.zoomStep(from: 1, up: true) == 1.1)
    #expect(AppPreferences.zoomStep(from: 1, up: false) == 0.9)
    #expect(AppPreferences.zoomStep(from: 1.5, up: true) == nil)
    #expect(AppPreferences.zoomStep(from: 0.8, up: false) == nil)
    let prefs = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"uiZoom":7}"#.utf8))
    #expect(prefs.uiZoom == 1)
}
