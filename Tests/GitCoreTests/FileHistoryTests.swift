import Foundation
import Testing
@testable import GitCore

@Test func fileHistoryArgsMatchCSharp() {
    #expect(FileHistory.args(path: "src/a.swift") == [
        "log", "--no-show-signature", "--date-order", "-n", "10000", "--decorate=no",
        "--format=@%H%x00%P%x00%aN±%aE%x00%at%x00%s", "--follow", "--name-status", "--", "src/a.swift",
    ])
    let dir = FileHistory.args(path: "src", head: "abc", isDirectory: true)
    #expect(!dir.contains("--follow"))
    #expect(dir.suffix(3) == ["abc", "--", "src"])
}

@Test func fileHistoryFollowsRenamesLikeCSharp() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-filehistory-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let body = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
    try body.write(to: repo.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "add old"], in: repo)
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("dir"), withIntermediateDirectories: true)
    _ = try await Git.run(["mv", "old.txt", "dir/new.txt"], in: repo)
    _ = try await Git.run(["commit", "-m", "rename"], in: repo)
    try (body + "more\n").write(to: repo.appendingPathComponent("dir/new.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "edit"], in: repo)

    let versions = try await FileHistory.load(path: "dir/new.txt", in: repo)
    #expect(versions.map(\.commit.subject) == ["edit", "rename", "add old"])
    #expect(versions.map { $0.change?.status } == ["M", "R", "A"])
    #expect(versions[1].change?.originalPath == "old.txt")
    #expect(versions[1].change?.path == "dir/new.txt")
    #expect(versions[2].change?.path == "old.txt")
    #expect(versions[0].commit.author == "Test User")
    #expect(versions[0].commit.email == "t@example.com")
    #expect(versions[2].commit.parents.isEmpty)
    #expect(versions[0].commit.parents.count == 1)

    let dirVersions = try await FileHistory.load(path: "dir", isDirectory: true, in: repo)
    #expect(dirVersions.map(\.commit.subject) == ["edit", "rename"])
}

@Test func fileHistoryDiffTargetsMatchCSharp() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-filehistory-diff-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "T"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let body = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
    try body.write(to: repo.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "add old"], in: repo)
    _ = try await Git.run(["mv", "old.txt", "new.txt"], in: repo)
    try (body + "renamed\n").write(to: repo.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "rename"], in: repo)
    try (body + "renamed\nmore\n").write(to: repo.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "edit"], in: repo)

    let v = try await FileHistory.load(path: "new.txt", in: repo)
    let (edit, rename, add) = (v[0], v[1], v[2])

    // One version: a rename diffs `<parent>:<old>` with `<sha>:<new>` and no pathspec.
    let renameTarget = try #require(FileHistory.diffTarget(for: rename))
    #expect(TextDiffCommand.args(for: renameTarget).suffix(2) == ["\(add.commit.sha):old.txt", "\(rename.commit.sha):new.txt"])
    #expect(!TextDiffCommand.args(for: renameTarget).contains("--"))
    #expect(FileHistory.diffTarget(for: edit) == .commit(edit.commit, edit.change!))
    #expect(FileHistory.diffTarget(for: add) == .commit(add.commit, add.change!))
    let renameDiff = await TextDiffCommand.load(for: renameTarget, in: repo)
    #expect(renameDiff.textDiff?.lines.map(\.content).contains("renamed") == true)

    // Two versions across the rename: one diff with both edits.
    let across = try #require(FileHistory.diffTarget(from: add, to: edit))
    #expect(across == .fileVersions(base: add.commit.sha, target: edit.commit.sha,
                                    file: FileChange(status: "R", path: "new.txt", originalPath: "old.txt")))
    let added = await TextDiffCommand.load(for: across, in: repo).textDiff?.lines.filter { $0.type == .added }.map(\.content)
    #expect(added == ["renamed", "more"])

    // Same path: a plain revision diff, and swapping reverses it.
    #expect(FileHistory.diffTarget(from: rename, to: edit) == .revisions(base: rename.commit.sha, target: edit.commit.sha,
                                                                        file: FileChange(status: "M", path: "new.txt")))
    let back = try #require(FileHistory.diffTarget(from: edit, to: rename))
    let removed = await TextDiffCommand.load(for: back, in: repo).textDiff?.lines.filter { $0.type == .deleted }.map(\.content)
    #expect(removed == ["more"])
}

@Test func fileHistoryCompareWithDeletedVersionUsesEmptyTree() {
    let sha = String(repeating: "a", count: 40), other = String(repeating: "b", count: 40)
    let deleted = FileVersion(commit: Commit(sha: sha, parents: [other], refs: [], author: "", email: "", date: .now, subject: "rm"),
                              change: FileChange(status: "D", path: "a.txt"))
    let kept = FileVersion(commit: Commit(sha: other, parents: [], refs: [], author: "", email: "", date: .now, subject: "add"),
                           change: FileChange(status: "A", path: "a.txt"))
    #expect(FileHistory.diffTarget(from: deleted, to: kept) == .revisions(base: TextDiffCommand.emptyTreeSHA1, target: other,
                                                                          file: FileChange(status: "A", path: "a.txt")))
    #expect(FileHistory.diffTarget(from: kept, to: deleted) == .revisions(base: other, target: TextDiffCommand.emptyTreeSHA1,
                                                                          file: FileChange(status: "D", path: "a.txt")))
}
