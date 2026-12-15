import Foundation
import Testing
@testable import GitCore

@Test func branchTreeGroupsSlashBranchesUnderFoldersAndRemotes() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/main", ahead: 2, behind: 1),
        Branch(ref: "refs/heads/feature/a", name: "feature/a", isRemote: false),
        Branch(ref: "refs/heads/feature/b", name: "feature/b", isRemote: false),
        Branch(ref: "refs/heads/feature/nested/deep", name: "feature/nested/deep", isRemote: false),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
        Branch(ref: "refs/remotes/origin/release/1.0", name: "origin/release/1.0", isRemote: true),
    ]
    let remotes = [Remote(name: "origin", url: "https://example.com/repo.git")]

    let tree = BranchTree.build(branches: branches, remotes: remotes)

    // Locals: "feature" folder sorts before "main" leaf
    #expect(tree.locals.count == 2)
    #expect(tree.locals[0].name == "feature")
    #expect(tree.locals[0].path == "refs/heads/feature")
    #expect(tree.locals[0].count == 3)
    #expect(tree.locals[0].children.map(\.name) == ["nested", "a", "b"])
    #expect(tree.locals[0].children[0].children.map(\.name) == ["deep"])
    #expect(tree.locals[1].name == "main")
    #expect(tree.locals[1].branch?.ahead == 2)
    #expect(tree.locals[1].branch?.behind == 1)

    // Remotes: "origin" root with "release" folder and "main"
    #expect(tree.remotes.count == 1)
    #expect(tree.remotes[0].name == "origin")
    #expect(tree.remotes[0].count == 2)
    #expect(tree.remotes[0].children.map(\.name) == ["release", "main"])
    #expect(tree.remotes[0].children[0].children.map(\.name) == ["1.0"])
}

@Test func folderExpandStateSurvivesRestart() throws {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("sg-uistate-\(UUID().uuidString)")
        .appendingPathComponent("states.json")
    defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

    let store1 = RepoUIStateStore(fileURL: tmp)
    let repoPath = "/tmp/example-repo"
    var state = RepoUIState()
    state.expandedNodes = ["refs/heads/feature", "refs/remotes/origin"]
    try store1.save(state, for: repoPath)

    // Reload with a fresh store instance (simulating app restart)
    let store2 = RepoUIStateStore(fileURL: tmp)
    let restored = store2.load(for: repoPath)
    #expect(restored.expandedNodes == ["refs/heads/feature", "refs/remotes/origin"])
}

@Test func branchTreeFilterKeepsMatchingBranchesAndUpdatesFolderCounts() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true),
        Branch(ref: "refs/heads/feature/design-tokens", name: "feature/design-tokens", isRemote: false),
        Branch(ref: "refs/heads/feature/graph-lanes", name: "feature/graph-lanes", isRemote: false),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
        Branch(ref: "refs/remotes/origin/feature/design-tokens", name: "origin/feature/design-tokens", isRemote: true),
    ]
    let remotes = [Remote(name: "origin", url: "https://example.com/repo.git")]
    let tree = BranchTree.build(branches: branches, remotes: remotes)

    let filteredLocals = BranchTree.filter(tree.locals, query: "DESIGN")
    #expect(filteredLocals.count == 1)
    #expect(filteredLocals[0].name == "feature")
    #expect(filteredLocals[0].count == 1)
    #expect(filteredLocals[0].children.map(\.name) == ["design-tokens"])

    let filteredRemotes = BranchTree.filter(tree.remotes, query: "design")
    #expect(filteredRemotes.count == 1)
    #expect(filteredRemotes[0].name == "origin")
    #expect(filteredRemotes[0].count == 1)

    #expect(BranchTree.filter(tree.locals, query: "   ") == tree.locals)
    #expect(BranchTree.filter(tree.locals, query: "nonexistent").isEmpty)
}
