import Foundation
import Testing
@testable import GitCore

@Test func imageDiffSourcesPerTarget() {
    let commit = Commit(sha: "new", parents: ["old"], refs: [], author: "", email: "", date: Date(), subject: "")
    #expect(ImageDiff.sources(for: .commit(commit, FileChange(status: "M", path: "a.png"))) == (.blob("old:a.png"), .blob("new:a.png")))
    #expect(ImageDiff.sources(for: .commit(commit, FileChange(status: "A", path: "a.png"))).old == .none)
    #expect(ImageDiff.sources(for: .commit(commit, FileChange(status: "R", path: "b.png", originalPath: "a.png"))).old == .blob("old:a.png"))

    let modified = LocalChange(index: .modified, workTree: .modified, path: "i.png")
    #expect(ImageDiff.sources(for: .local(modified, isStaged: false)) == (.blob(":i.png"), .workTree("i.png")))
    #expect(ImageDiff.sources(for: .local(modified, isStaged: true)) == (.blob("HEAD:i.png"), .blob(":i.png")))
    let untracked = LocalChange(index: .none, workTree: .untracked, path: "n.png")
    #expect(ImageDiff.sources(for: .local(untracked, isStaged: false)).old == .none)

    #expect(ImageDiff.sources(for: .revisions(base: "a", target: "", file: FileChange(status: "M", path: "x.png"))) == (.blob("a:x.png"), .workTree("x.png")))
    #expect(ImageDiff.isImage("Assets/Logo.PNG"))
    #expect(!ImageDiff.isImage("icon.bin"))
}
