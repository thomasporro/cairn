import Foundation
import GitCore
import Testing

@Test func workspaceStoreReturnsDefaultWorkspaceWhenMissing() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sg-ws-\(UUID().uuidString)")
    let store = WorkspaceStore(fileURL: dir.appendingPathComponent("workspaces.json"))

    let state = store.load()
    #expect(state.workspaces.count == 1)
    #expect(state.activeWorkspace.name == "Default")
    #expect(state.activeWorkspace.color == "system")
    #expect(state.activeWorkspace.repos.isEmpty)
}

@Test func workspaceStoreRoundTripsWorkspacesAndActiveSelection() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sg-ws-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = WorkspaceStore(fileURL: dir.appendingPathComponent("workspaces.json"))
    let work = Workspace(
        name: "Work",
        color: "blue",
        repos: ["/tmp/repo-a", "/tmp/repo-b"],
        activeRepo: "/tmp/repo-b"
    )
    let oss = Workspace(
        name: "Open Source",
        color: "mint",
        repos: ["/tmp/repo-c"],
        activeRepo: "/tmp/repo-c"
    )
    let initial = WorkspaceState(workspaces: [work, oss], activeWorkspaceID: oss.id)
    try store.save(initial)

    let loaded = store.load()
    #expect(loaded == initial)
    #expect(loaded.activeWorkspace == oss)
    #expect(loaded.workspaces[0].repos == ["/tmp/repo-a", "/tmp/repo-b"])
    #expect(loaded.workspaces[0].activeRepo == "/tmp/repo-b")
}

@Test func workspaceStateClampsInvalidActiveIDToFirstWorkspace() {
    let first = Workspace(name: "Primary", color: "indigo")
    let second = Workspace(name: "Secondary", color: "orange")
    let state = WorkspaceState(workspaces: [first, second], activeWorkspaceID: UUID())
    #expect(state.activeWorkspaceID == first.id)
    #expect(state.activeWorkspace == first)
}
