import Foundation
import Testing
@testable import GitCore

@Test func revisionDirectoryArgsAndOrdering() {
    #expect(RevisionFiles.directoryArgs(revision: "HEAD") == ["ls-tree", "HEAD"])
    #expect(RevisionFiles.directoryArgs(revision: "HEAD", path: "src") == ["ls-tree", "HEAD", "src/"])
    #expect(RevisionFiles.directoryArgs(revision: "HEAD", path: "src/") == ["ls-tree", "HEAD", "src/"])
    #expect(RevisionFiles.ancestorDirectories(of: "README.md") == [])
    #expect(RevisionFiles.ancestorDirectories(of: "src/ui/view.swift") == ["src", "src/ui"])

    let dirOut = """
    100644 blob ccc\tsrc/file10.swift
    100644 blob ddd\tsrc/file2.swift
    040000 tree eee\tsrc/ui
    160000 commit 999\tsrc/vendor
    """
    let parsed = RevisionFiles.parseDirectory(dirOut)
    #expect(parsed.map(\.name) == ["ui", "file2.swift", "file10.swift", "vendor"])
    #expect(parsed[0].kind == .tree && parsed[0].children == nil)
    #expect(parsed[3].kind == .commit && parsed[3].children == nil)
}

@Test func revisionDirectoryPutsFoldersFirstThenNumericName() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-revdir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("src/ui"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    try Data("readme".utf8).write(to: repo.appendingPathComponent("README.md"))
    try Data("a".utf8).write(to: repo.appendingPathComponent("src/file10.swift"))
    try Data("b".utf8).write(to: repo.appendingPathComponent("src/file2.swift"))
    try Data("c".utf8).write(to: repo.appendingPathComponent("src/ui/view.swift"))
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "c1"], in: repo)

    let root = try await RevisionFiles.directory(revision: "HEAD", in: repo)
    #expect(root.map(\.path) == ["src", "README.md"])
    #expect(root.map(\.kind) == [.tree, .blob])

    let src = try await RevisionFiles.directory(revision: "HEAD", path: "src", in: repo)
    #expect(src.map(\.path) == ["src/ui", "src/file2.swift", "src/file10.swift"])

    let allPaths = try await RevisionFiles.allFilePaths(revision: "HEAD", in: repo)
    let filtered = RevisionFiles.filterPaths(allPaths, query: "file")
    #expect(filtered.map(\.path) == ["src/file2.swift", "src/file10.swift"])
}

@Test func saveRevisionFileWritesBytes() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-revfiles-\(UUID().uuidString)")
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
    #expect(try await RevisionFiles.directory(revision: "HEAD", in: repo).map(\.path) == ["blob.bin"])
}
