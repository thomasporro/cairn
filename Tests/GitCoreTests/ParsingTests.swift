import Testing
@testable import GitCore

@Test func parsesLog() {
    let out = "abc\0p1 p2\0HEAD -> refs/heads/master, tag: refs/tags/v1, refs/remotes/origin/HEAD, refs/remotes/origin/master\0Ann\0a@x\0" + "1700000000\0Fix: a, b\nbad line\n"
    let commits = Log.parse(out)
    #expect(commits.count == 1)
    #expect(commits[0].parents == ["p1", "p2"])
    #expect(commits[0].refs == ["master", "v1", "origin/master"])
    #expect(commits[0].subject == "Fix: a, b")
    #expect(commits[0].date.timeIntervalSince1970 == 1700000000)
}

@Test func parsesRefs() {
    let branches = Refs.parse("refs/heads/main\nrefs/remotes/origin/HEAD\nrefs/remotes/origin/main\n")
    #expect(branches.map(\.name) == ["main", "origin/main"])
    #expect(branches.map(\.isRemote) == [false, true])
}

@Test func parsesBranchesWithHeadSHA() {
    let out = "refs/heads/main\0*\0refs/remotes/origin/main\0[ahead 2]\0aaa1111\nrefs/remotes/origin/HEAD\0 \0\0\0aaa1111\nrefs/remotes/origin/feature\0 \0\0\0bbb2222\n"
    let branches = Branches.parse(out)
    #expect(branches.count == 2)
    #expect(branches[0].name == "main")
    #expect(branches[0].isCurrent == true)
    #expect(branches[0].ahead == 2)
    #expect(branches[0].head == "aaa1111")
    #expect(branches[1].name == "origin/feature")
    #expect(branches[1].isRemote == true)
    #expect(branches[1].head == "bbb2222")
}

@Test func parsesNameStatus() {
    let files = Diff.parse("M\0a.txt\0R100\0old.txt\0new.txt\0A\0dir/b c.txt\0")
    #expect(files.map(\.path) == ["a.txt", "new.txt", "dir/b c.txt"])
    #expect(files.map(\.status) == ["M", "R", "A"])
}
