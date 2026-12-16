import Foundation
import Testing
@testable import GitCore

@Test func amendParseSkipsConflictsAndKeepsRenames() {
    let out = "M\0a.txt\0R087\0old name.txt\0new [1].txt\0U\0clash.txt\0D\0gone.txt\0"
    let changes = AmendedChanges.parse(out, parent: "p")
    #expect(changes.map(\.path) == ["a.txt", "new [1].txt", "gone.txt"])
    #expect(changes.map(\.index) == [.modified, .renamed, .deleted])
    #expect(changes[1].originalPath == "old name.txt")
    #expect(changes.allSatisfy { $0.amendParent == "p" && !$0.isUnstaged })
    #expect(changes[2].committedRevision == "p")
    #expect(changes[0].committedRevision == "HEAD")
}

/// Commit 1: keep, edit, gone, old name. Commit 2 edits `edit.txt`, adds `[id].txt`, deletes `gone.txt`, renames.
private func amendRepo() async throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-amend-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for args in [["init", "-b", "main"], ["config", "user.name", "Test"], ["config", "user.email", "test@example.com"],
                 ["config", "commit.gpgsign", "false"]] {
        _ = try await Git.run(args, in: dir)
    }
    try write("keep\n", "keep.txt", in: dir)
    try write(numbered(), "edit.txt", in: dir)
    try write("gone\n", "gone.txt", in: dir)
    try write(numbered("r"), "old name.txt", in: dir)
    _ = try await Git.run(["add", "-A"], in: dir)
    _ = try await Git.run(["commit", "-m", "one"], in: dir)
    try write(numbered(changing: [2, 28]), "edit.txt", in: dir)
    try write("id\n", "[id].txt", in: dir)
    _ = try await Git.run(["add", "-A"], in: dir)
    _ = try await Git.run(["rm", "-q", "gone.txt"], in: dir)
    _ = try await Git.run(["mv", "old name.txt", "new name.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "two"], in: dir)
    return dir
}

private func numbered(_ prefix: String = "line", changing: Set<Int> = []) -> String {
    (1...30).map { "\(prefix) \($0)\(changing.contains($0) ? " changed" : "")\n" }.joined()
}

private func write(_ text: String, _ path: String, in dir: URL) throws {
    try Data(text.utf8).write(to: dir.appendingPathComponent(path))
}

private func summary(_ changes: [LocalChange]) -> [String] {
    changes.map { $0.index.badge + " " + $0.path }.sorted()
}

private func unstaged(in dir: URL) async throws -> [String] {
    LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir))
        .filter(\.isUnstaged).map { $0.workTree.badge + " " + $0.path }.sorted()
}

@Test func amendListsTheWholeCommitAndUnstagesWhatHEADHas() async throws {
    let dir = try await amendRepo()
    defer { try? FileManager.default.removeItem(at: dir) }
    try write("keep 2\n", "keep.txt", in: dir)
    _ = try await Git.run(["add", "keep.txt"], in: dir)

    var staged = try await AmendedChanges.load(in: dir)
    #expect(summary(staged) == ["A [id].txt", "D gone.txt", "M edit.txt", "M keep.txt", "R new name.txt"])

    // The diff shows the change that is already in HEAD, not "nothing".
    let edit = try #require(staged.first { $0.path == "edit.txt" })
    let diff = await TextDiffCommand.load(for: .local(edit, isStaged: true), in: dir)
    #expect(diff.textDiff?.addedLines == 2)

    let patch = dir.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).patch")
    defer { try? FileManager.default.removeItem(at: patch) }
    try await PatchArchiveCommand.saveLocalChangesAsPatch([edit], isStaged: true, saveTo: patch, in: dir)
    #expect(try String(contentsOf: patch, encoding: .utf8).contains("+line 2 changed"))

    // Unstage an added, a deleted and a renamed file of HEAD.
    try await Staging.unstage(staged.filter { $0.path != "edit.txt" && $0.path != "keep.txt" }, in: dir)
    staged = try await AmendedChanges.load(in: dir)
    #expect(summary(staged) == ["M edit.txt", "M keep.txt"])
    #expect(try await unstaged(in: dir) == ["? [id].txt", "? new name.txt", "D gone.txt", "D old name.txt"])
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("[id].txt").path))

    try await CommitCommand.commit(message: "two again", amend: true, in: dir)
    let written = try await Git.run(["diff", "--name-status", "HEAD~1", "HEAD"], in: dir)
    #expect(written == "M\tedit.txt\nM\tkeep.txt\n")
    #expect(try await Git.run(["rev-list", "--count", "HEAD"], in: dir) == "2\n")
}

@Test func amendUnstagesOneHunkThatHEADHas() async throws {
    let dir = try await amendRepo()
    defer { try? FileManager.default.removeItem(at: dir) }
    let edit = try #require(try await AmendedChanges.load(in: dir).first { $0.path == "edit.txt" })
    let diff = try #require(await TextDiffCommand.load(for: .local(edit, isStaged: true), in: dir).textDiff)
    let hunks = PatchGenerator.hunks(in: diff)
    #expect(hunks.count == 2)
    let patch = try #require(PatchGenerator.generate(
        path: edit.path, diff: diff, selectedLineIndices: hunks[0].changedLineIndices, revert: true
    ))
    try await ApplyCommand.apply(patch: patch, mode: .unstage, in: dir)

    #expect(try await Git.run(["show", ":edit.txt"], in: dir) == numbered(changing: [28]))
    #expect(try String(contentsOf: dir.appendingPathComponent("edit.txt"), encoding: .utf8) == numbered(changing: [2, 28]))
}

@Test(arguments: ["sha1", "sha256"])
func amendFirstCommitComparesWithTheEmptyTree(format: String) async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-amend-root-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for args in [["init", "-b", "main", "--object-format=\(format)"], ["config", "user.name", "Test"],
                 ["config", "user.email", "test@example.com"], ["config", "commit.gpgsign", "false"]] {
        _ = try await Git.run(args, in: dir)
    }
    try write("a\n", "a.txt", in: dir)
    try write("b\n", "b.txt", in: dir)
    _ = try await Git.run(["add", "-A"], in: dir)
    _ = try await Git.run(["commit", "-m", "root"], in: dir)

    let staged = try await AmendedChanges.load(in: dir)
    #expect(summary(staged) == ["A a.txt", "A b.txt"])
    let diff = await TextDiffCommand.load(for: .local(staged[0], isStaged: true), in: dir)
    #expect(diff.textDiff?.addedLines == 1)

    try await Staging.unstage([staged[0]], in: dir)
    #expect(try await unstaged(in: dir) == ["? a.txt"])
    try await CommitCommand.commit(message: "root", amend: true, in: dir)
    #expect(try await Git.run(["ls-tree", "--name-only", "HEAD"], in: dir) == "b.txt\n")
}

@Test func amendMergeComparesWithItsFirstParent() async throws {
    let dir = try await amendRepo()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = try await Git.run(["checkout", "-q", "-b", "topic"], in: dir)
    try write("topic\n", "topic.txt", in: dir)
    _ = try await Git.run(["add", "-A"], in: dir)
    _ = try await Git.run(["commit", "-m", "topic"], in: dir)
    _ = try await Git.run(["checkout", "-q", "main"], in: dir)
    _ = try await Git.run(["merge", "--no-ff", "-m", "merge", "topic"], in: dir)

    let staged = try await AmendedChanges.load(in: dir)
    #expect(summary(staged) == ["A topic.txt"])
    try await Staging.unstage(staged, in: dir)
    try await CommitCommand.commit(message: "merge", amend: true, in: dir)
    #expect(try await Git.run(["diff", "--name-only", "HEAD^1", "HEAD"], in: dir) == "")
    #expect(try await Git.run(["rev-list", "--parents", "--max-count=1", "HEAD"], in: dir).split(separator: " ").count == 3)
}

@Test(arguments: [true, false])
func unstagingTheOnlyHunkRestoresAddedAndDeletedFiles(amend: Bool) async throws {
    let dir = try await amendRepo()
    defer { try? FileManager.default.removeItem(at: dir) }
    // Without Amend, the same changes staged on top of commit one.
    if !amend { _ = try await Git.run(["reset", "--soft", "HEAD~1"], in: dir) }
    func staged() async throws -> [LocalChange] {
        if amend { return try await AmendedChanges.load(in: dir) }
        return LocalChanges.parse(try await Git.run(LocalChanges.args(), in: dir)).filter(\.isStaged)
    }
    for path in ["[id].txt", "gone.txt"] {
        let change = try #require(try await staged().first { $0.path == path })
        let diff = try #require(await TextDiffCommand.load(for: .local(change, isStaged: true), in: dir).textDiff)
        try await ApplyCommand.apply(
            lines: PatchGenerator.hunks(in: diff)[0].changedLineIndices, of: change, diff: diff, mode: .unstage, in: dir
        )
    }
    #expect(summary(try await staged()) == ["M edit.txt", "R new name.txt"])
    #expect(try await Git.run(["show", ":gone.txt"], in: dir) == "gone\n")
}

@Test func unstagingSomeLinesOfADeletedFileKeepsThoseLines() async throws {
    let dir = try await amendRepo()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = try await Git.run(["rm", "-q", "edit.txt"], in: dir)
    let change = LocalChange(index: .deleted, workTree: .none, path: "edit.txt")
    let diff = try #require(await TextDiffCommand.load(for: .local(change, isStaged: true), in: dir).textDiff)
    try await ApplyCommand.apply(lines: [3, 4], of: change, diff: diff, mode: .unstage, in: dir)
    #expect(try await Git.run(["show", ":edit.txt"], in: dir) == "line 3\nline 4\n")
}
