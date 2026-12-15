import Foundation
import Testing
@testable import GitCore

@Test func lfsCommandArgsMatchCSharp() {
    #expect(LFSCommand.installArgs == ["lfs", "install", "--local"])
    #expect(LFSCommand.trackArgs(pattern: "*.psd", isFilenameMode: false) == ["lfs", "track", "*.psd"])
    #expect(LFSCommand.trackArgs(pattern: "assets/hero.png", isFilenameMode: true) == ["lfs", "track", "--filename", "assets/hero.png"])
    #expect(LFSCommand.fetchArgs(remote: "origin") == ["lfs", "fetch", "origin"])
    #expect(LFSCommand.pullArgs(remote: "origin") == ["lfs", "pull", "origin"])
    #expect(LFSCommand.pushArgs(remote: "origin") == ["lfs", "push", "origin"])
    #expect(LFSCommand.pruneArgs == ["lfs", "prune"])
    #expect(LFSCommand.locksArgs(remote: "origin") == ["lfs", "locks", "--json", "--remote=origin"])
    #expect(LFSCommand.lockArgs(remote: "origin", path: "art/logo.psd") == ["lfs", "lock", "--remote=origin", "art/logo.psd"])
    #expect(LFSCommand.unlockArgs(remote: "origin", path: "art/logo.psd", force: false) == ["lfs", "unlock", "--remote=origin", "art/logo.psd"])
    #expect(LFSCommand.unlockArgs(remote: "origin", path: "art/logo.psd", force: true) == ["lfs", "unlock", "--remote=origin", "-f", "art/logo.psd"])
}

@Test func lfsLocksJsonParserReadsLocksAndOwners() {
    let json = """
    [
      {"id": "101", "path": "Assets/Hero.psd", "owner": {"name": "Alex Rivera"}},
      {"id": "102", "path": "Audio/Theme.wav", "owner": {"name": "Sam Chen"}}
    ]
    """
    let locks = LFSCommand.parseLocks(json)
    #expect(locks.count == 2)
    #expect(locks[0].id == "101")
    #expect(locks[0].path == "Assets/Hero.psd")
    #expect(locks[0].ownerName == "Alex Rivera")
    #expect(LFSCommand.parseLocks("not-json").isEmpty)
}

@Test func lfsIsEnabledDetectsHooksAndGitattributes() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SourceGit-lfs-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(!LFSCommand.isEnabled(in: dir))

    try "*.psd filter=lfs diff=lfs merge=lfs -text\n".write(
        to: dir.appendingPathComponent(".gitattributes"),
        atomically: true,
        encoding: .utf8
    )
    #expect(LFSCommand.isEnabled(in: dir))
}
