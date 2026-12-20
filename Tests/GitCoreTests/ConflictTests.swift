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

@Test func resolvingADeletionConflictRemovesOrKeepsTheFileThenSkipLeavesHeadAlone() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-conflict-delete-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func write(_ name: String, _ text: String) throws {
        try text.write(to: repo.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    func commit(_ message: String) async throws {
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-qm", message], in: repo)
    }

    _ = try await Git.run(["init", "-q", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try write("x.txt", "base x\n")
    try write("y.txt", "base y\n")
    try await commit("initial")

    _ = try await Git.run(["checkout", "-q", "-b", "topic"], in: repo)
    try write("x.txt", "topic x\n")
    try FileManager.default.removeItem(at: repo.appendingPathComponent("y.txt"))
    try await commit("topic")

    _ = try await Git.run(["checkout", "-q", "main"], in: repo)
    try FileManager.default.removeItem(at: repo.appendingPathComponent("x.txt"))
    try write("y.txt", "main y\n")
    try await commit("main")
    let head = try await Git.run(["rev-parse", "HEAD"], in: repo)

    _ = try? await Git.run(["cherry-pick", "topic"], in: repo)
    #expect(InProgressCommand.detect(in: repo)?.operation == .cherryPick)
    let changes = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(changes.first { $0.path == "x.txt" }?.conflictReason == .deletedByUs)
    #expect(changes.first { $0.path == "y.txt" }?.conflictReason == .deletedByThem)

    // Mine: x.txt stays deleted, y.txt keeps main's text.
    try await ConflictCommand.resolve(changes: changes, side: .mine, in: repo)
    #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("x.txt").path))
    #expect(try String(contentsOf: repo.appendingPathComponent("y.txt"), encoding: .utf8) == "main y\n")
    let after = LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
    #expect(!after.contains { $0.isConflicted })

    try await InProgressCommand.skipOperation(.cherryPick, in: repo)
    #expect(InProgressCommand.detect(in: repo) == nil)
    let headAfterSkip = try await Git.run(["rev-parse", "HEAD"], in: repo)
    #expect(headAfterSkip == head)
}

@Test func detectsAPatchBeingAppliedWithItsProgress() throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-am-\(UUID().uuidString)")
    let apply = repo.appendingPathComponent(".git/rebase-apply")
    try FileManager.default.createDirectory(at: apply, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    try "".write(to: apply.appendingPathComponent("applying"), atomically: true, encoding: .utf8)
    try "3\n".write(to: apply.appendingPathComponent("next"), atomically: true, encoding: .utf8)
    try "5\n".write(to: apply.appendingPathComponent("last"), atomically: true, encoding: .utf8)
    #expect(InProgressCommand.detect(in: repo) == InProgressState(operation: .applyPatch, headLabel: "", sourceLabel: "(2/5)"))
    try FileManager.default.removeItem(at: apply.appendingPathComponent("last"))
    #expect(InProgressCommand.detect(in: repo)?.sourceLabel == "")
}

@Test func refusesATerminalMergeTool() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-mergetool-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    _ = try await Git.run(["config", "merge.guitool", "nvimdiff"], in: repo)
    #expect(await ConflictCommand.configuredMergeTool(in: repo) == "nvimdiff")
    let error = await #expect(throws: ConflictError.self) {
        try await ConflictCommand.openExternalMergeTool(path: "a.txt", customCommand: "  ", in: repo)
    }
    #expect(error?.errorDescription?.contains("\"nvimdiff\"") == true)
}
