import Foundation
import Testing
@testable import GitCore

@Test func worktreeListPorcelainParser() {
    let out = """
    worktree /repo/main
    HEAD 1111111111111111111111111111111111111111
    branch refs/heads/main

    worktree /repo/wt/feature
    HEAD 2222222222222222222222222222222222222222
    branch refs/heads/feature/login
    locked reason here

    worktree /repo/wt/detached
    HEAD 3333333333333333333333333333333333333333
    detached
    prunable gitdir file points to non-existent location

    worktree /repo/bare.git
    bare
    """
    let list = Worktrees.parse(out)
    #expect(list.map(\.path) == ["/repo/main", "/repo/wt/feature", "/repo/wt/detached", "/repo/bare.git"])
    #expect(list[1].branchName == "feature/login" && list[1].isLocked && list[1].name == "feature")
    #expect(list[2].isDetached && list[2].branch.isEmpty && list[2].head.hasPrefix("3333"))
    #expect(list[3].isBare)
}

@Test func worktreeArgs() {
    #expect(Worktrees.addArgs(path: "/w", newBranch: "x") == ["worktree", "add", "-b", "x", "/w"])
    #expect(Worktrees.addArgs(path: "/w", existingBranch: "dev") == ["worktree", "add", "-B", "dev", "/w", "dev"])
    #expect(Worktrees.removeArgs(path: "/w", force: true) == ["worktree", "remove", "-f", "/w"])
}
