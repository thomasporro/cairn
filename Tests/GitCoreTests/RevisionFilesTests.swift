import Foundation
import Testing
@testable import GitCore

@Test func revisionTreeFoldersFirstThenNumericName() {
    let out = """
    100644 blob aaa\tREADME.md
    040000 tree bbb\tsrc
    100644 blob ccc\tsrc/file10.swift
    100644 blob ddd\tsrc/file2.swift
    040000 tree eee\tsrc/ui
    100644 blob fff\tsrc/ui/view.swift
    160000 commit 999\tvendor
    """
    let tree = RevisionFiles.parseTree(out)
    #expect(tree.map(\.name) == ["src", "README.md", "vendor"])
    #expect(tree[0].children?.map(\.name) == ["ui", "file2.swift", "file10.swift"])
    #expect(tree[0].children?[0].children?.map(\.path) == ["src/ui/view.swift"])
    #expect(tree[2].kind == .commit && tree[2].children == nil)
}

@Test func saveRevisionFileWritesBytes() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-revfiles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let bytes = Data([0x89, 0x50, 0x00, 0xFF, 0x0A, 0x41])
    try bytes.write(to: repo.appendingPathComponent("blob.bin"))
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c1"], in: repo)
    try Data("changed".utf8).write(to: repo.appendingPathComponent("blob.bin"))

    let dest = repo.appendingPathComponent("saved.bin")
    try await RevisionFiles.save(revision: "HEAD", path: "blob.bin", to: dest, in: repo)
    #expect(try Data(contentsOf: dest) == bytes)
    #expect(RevisionFiles.isBinary(bytes))
    #expect(!RevisionFiles.isBinary(Data("text".utf8)))
    #expect(try await RevisionFiles.tree(revision: "HEAD", in: repo).map(\.path) == ["blob.bin"])
}
