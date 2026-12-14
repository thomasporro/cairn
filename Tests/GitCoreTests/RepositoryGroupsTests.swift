import Foundation
import Testing
@testable import GitCore

@Test func welcomeTreeSavesAndRestores() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-groups-\(UUID().uuidString)")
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
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-scan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for path in ["one/.git", "deep/a/b/two/.git", "one/inner/.git", ".hidden/three/.git", "plain/src"] {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    #expect(RepositoryScanner.scan(root).map(\.lastPathComponent) == ["two", "one"])
}
