import Foundation
import Testing
@testable import GitCore

@Test func welcomeTreeSavesAndRestores() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-groups-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("recent.json")

    var entries = [RepositoryEntry(path: "/r/a"), RepositoryEntry(path: "/r/b"), RepositoryEntry(path: "/r/c")]
    var groups = ["Work", "Empty"]
    RepositoryGroups.move("/r/a", toGroup: "Work/Clients", in: &entries)
    RepositoryGroups.move("/r/b", toGroup: "Work", in: &entries)
    entries[2].name = "Renamed C"
    let store = RecentRepositoryStore(fileURL: file)
    try store.save(entries)
    try store.saveGroups(groups)

    let restored = RecentRepositoryStore(fileURL: file)
    let tree = RepositoryGroups.tree(entries: restored.load(), groups: restored.loadGroups())
    #expect(tree.map(\.name) == ["Empty", "Work", "Renamed C"])
    #expect(tree[1].children?.map(\.name) == ["Clients", "b"])
    #expect(tree[1].children?[0].children?.map(\.id) == ["/r/a"])

    // Reopening keeps the group and name.
    try restored.recordOpen(URL(fileURLWithPath: "/r/a"))
    #expect(restored.load().first?.group == "Work/Clients")

    RepositoryGroups.renameGroup("Work", to: "Job", entries: &entries, groups: &groups)
    #expect(entries.map(\.group) == ["Job/Clients", "Job", nil])
    #expect(groups.sorted() == ["Empty", "Job"])
    RepositoryGroups.deleteGroup("Job", entries: &entries, groups: &groups)
    #expect(entries.map(\.path) == ["/r/c"])
    #expect(groups == ["Empty"])
}

@Test func oldRecentFilesWithoutGroupsStillLoad() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("old-recent-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data(#"[{"name":"x","path":"/r/x"}]"#.utf8).write(to: file)
    #expect(RecentRepositoryStore(fileURL: file).load().map(\.group) == [nil])
}

@Test func scannerFindsNestedRepositoriesButNotInsideThem() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-scan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for path in ["one/.git", "deep/a/b/two/.git", "one/inner/.git", ".hidden/three/.git", "plain/src"] {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    #expect(RepositoryScanner.scan(root).map(\.lastPathComponent) == ["two", "one"])
}

@Test func welcomeTreeSortsRepositoriesByName() {
    let entries = [RepositoryEntry(path: "/r/zeta"), RepositoryEntry(path: "/r/Alpha"), RepositoryEntry(path: "/r/beta")]
    #expect(RepositoryGroups.tree(entries: entries, groups: []).map(\.name) == ["Alpha", "beta", "zeta"])
}

@Test func recentListsOpenedEntriesNewestFirst() {
    var entries = (0..<4).map { RepositoryEntry(path: "/r/\($0)") }
    entries[1].lastOpened = Date(timeIntervalSince1970: 100)
    entries[2].lastOpened = Date(timeIntervalSince1970: 300)
    entries[3].lastOpened = Date(timeIntervalSince1970: 200)
    #expect(RepositoryGroups.recent(entries, limit: 2).map(\.path) == ["/r/2", "/r/3"])
}

@Test func recordOpenStampsLastOpened() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("recent-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = RecentRepositoryStore(fileURL: file)
    try store.recordOpen(URL(fileURLWithPath: "/r/a"))
    #expect(store.load().first?.lastOpened != nil)
}

@Test func repositoryHeadReadsBranchWorktreeAndDetached() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-head-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    let main = root.appendingPathComponent("main")
    let wtGitDir = main.appendingPathComponent(".git/worktrees/feature")
    try fm.createDirectory(at: wtGitDir, withIntermediateDirectories: true)
    try Data("ref: refs/heads/develop\n".utf8).write(to: main.appendingPathComponent(".git/HEAD"))
    try Data("0123456789abcdef0123456789abcdef01234567\n".utf8).write(to: wtGitDir.appendingPathComponent("HEAD"))
    let wt = root.appendingPathComponent("wt")
    try fm.createDirectory(at: wt, withIntermediateDirectories: true)
    try Data("gitdir: \(wtGitDir.path)\n".utf8).write(to: wt.appendingPathComponent(".git"))

    #expect(RepositoryHead.read(main.path) == RepositoryHead(branch: "develop", isDetached: false, worktreeOf: nil))
    #expect(RepositoryHead.read(wt.path) == RepositoryHead(branch: "0123456", isDetached: true, worktreeOf: main.standardizedFileURL.path))
    #expect(RepositoryHead.read(root.path) == nil)
}
