import Foundation
import Testing
@testable import GitCore

@Test func conflictArgsAndStateParserMatchCSharp() {
    #expect(ConflictCommand.checkoutSideArgs(side: .mine, pathspecFile: "/tmp/p") == [
        "--literal-pathspecs", "checkout", "--ours", "--pathspec-from-file=/tmp/p", "--pathspec-file-nul",
    ])
    #expect(ConflictCommand.checkoutSideArgs(side: .theirs, pathspecFile: "/tmp/p") == [
        "--literal-pathspecs", "checkout", "--theirs", "--pathspec-from-file=/tmp/p", "--pathspec-file-nul",
    ])
    #expect(InProgressCommand.continueArgs(for: .merge) == ["-c", "core.editor=true", "merge", "--continue"])
    #expect(InProgressCommand.continueArgs(for: .rebase) == ["rebase", "--continue"])
    #expect(InProgressCommand.abortArgs(for: .cherryPick) == ["cherry-pick", "--abort"])
    #expect(InProgressCommand.skipArgs(for: .merge) == nil)
    #expect(InProgressCommand.skipArgs(for: .rebase) == ["rebase", "--skip"])

    let unmergedDiff = """
    diff --cc file.txt
    ++<<<<<<< HEAD
     +ours
    ++=======
    + theirs
    ++>>>>>>> topic
    """
    #expect(ConflictCommand.parseFileState(unmergedDiff) == .unmergedText)
    #expect(ConflictCommand.parseFileState("Binary files a/img.png and b/img.png differ\n") == .unmergedBinary)
    #expect(ConflictCommand.parseFileState("diff --cc file.txt\n +resolved line\n") == .resolved)

    let customArgs = ConflictCommand.mergeToolArgs(path: "a.swift", customCommand: "opendiff \"$LOCAL\" \"$REMOTE\" -ancestor \"$BASE\" -merge \"$MERGED\"")
    #expect(customArgs.contains("--tool=cairn"))
    #expect(customArgs.last == "a.swift")
    #expect(ConflictCommand.mergeToolArgs(path: "a.swift", customCommand: nil) == ["mergetool", "-g", "--no-prompt", "a.swift"])
}

@Test func useMineAndUseTheirsResolveConflictAndStageFileThenContinueMerge() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-conflict-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "base\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "base\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)

    _ = try await Git.run(["checkout", "-b", "topic"], in: repo)
    try "theirs-a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "theirs-b\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "topic changes"], in: repo)

    _ = try await Git.run(["checkout", "main"], in: repo)
    try "mine-a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "mine-b\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "main changes"], in: repo)

    // Trigger merge conflict
    do {
        try await MergeCommand.merge(source: "topic", mode: .default, in: repo)
        Issue.record("Expected merge conflict")
    } catch {
        // Expected
    }

    let state = try #require(InProgressCommand.detect(in: repo))
    #expect(state.operation == .merge)

    let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    let conflictA = try #require(changes.first(where: { $0.path == "a.txt" && $0.isConflicted }))
    let conflictB = try #require(changes.first(where: { $0.path == "b.txt" && $0.isConflicted }))
    #expect(await ConflictCommand.queryFileState(conflictA, in: repo) == .unmergedText)
    // Staging everything skips files that still have markers, but takes one edited by hand.
    try "edited\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    #expect(await ConflictCommand.stageable(changes, in: repo).map(\.path) == ["b.txt"])

    // Resolve a.txt with Mine and b.txt with Theirs -> both resolved and staged
    try await ConflictCommand.resolve(changes: [conflictA], side: .mine, in: repo)
    try await ConflictCommand.resolve(changes: [conflictB], side: .theirs, in: repo)

    let afterResolve = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(!afterResolve.contains(where: { $0.isConflicted }))
    #expect(try String(contentsOf: repo.appendingPathComponent("a.txt"), encoding: .utf8) == "mine-a\n")
    #expect(try String(contentsOf: repo.appendingPathComponent("b.txt"), encoding: .utf8) == "theirs-b\n")

    // Continue merge completes cleanly
    try await InProgressCommand.continueOperation(.merge, in: repo)
    #expect(InProgressCommand.detect(in: repo) == nil)
}

@Test func onlyConflictsWithAFileOnBothSidesCanUseAMergeTool() {
    let lines = ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].map { "\($0) file.txt" }.joined(separator: "\n")
    let usable = LocalChanges.parse(lines).filter(\.conflictReason.canUseMergeTool)
    #expect(usable.map(\.conflictReason) == [.bothAdded, .bothModified])
}
