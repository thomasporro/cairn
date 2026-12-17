import Foundation
import Testing
@testable import GitCore

private func document(_ text: String, markerSize: Int = 7) throws -> ConflictDocument {
    try ConflictDocument(Data(text.utf8), markerSize: markerSize)
}

private func merged(_ text: String, _ resolutions: ConflictResolution?...) throws -> String {
    String(decoding: try document(text).merged(resolutions), as: UTF8.self)
}

/// A repository stopped in a merge of `topic` into `main`, both changing `path`. nil base: added on both sides.
private func conflictRepo(
    _ path: String = "a.txt", base: Data? = Data("base\n".utf8), mine: Data, theirs: Data, config: [String] = [],
    operation: [String] = ["merge", "topic"]
) async throws -> (repo: URL, change: LocalChange) {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-editor-\(UUID().uuidString)")
    let file = repo.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    for (key, value) in [("user.name", "Test"), ("user.email", "t@example.com"), ("core.autocrlf", "false"), ("merge.conflictStyle", "merge")] {
        _ = try await Git.run(["config", key, value], in: repo)
    }
    if !config.isEmpty { _ = try await Git.run(["config"] + config, in: repo) }
    if let base { try base.write(to: file) }
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "--allow-empty", "-m", "initial"], in: repo)
    for (branch, content) in [("topic", theirs), ("main", mine)] {
        _ = try await Git.run(branch == "main" ? ["checkout", "main"] : ["checkout", "-b", branch], in: repo)
        // Git removes a folder it emptied on checkout.
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file)
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-m", "\(branch) change"], in: repo)
    }
    _ = try? await Git.run(operation, in: repo)
    let change = try #require(try await status(repo).first { $0.path == path && $0.isConflicted })
    return (repo, change)
}

private func status(_ repo: URL) async throws -> [LocalChange] {
    LocalChanges.parse(try await Git.run(LocalChanges.args(), in: repo))
}

private let twoConflicts = """
top
<<<<<<< HEAD
m1
=======
t1
t2
>>>>>>> topic
middle
<<<<<<< HEAD
=======
t3
>>>>>>> topic
end

"""

@Test func everyConflictTakesItsOwnResolution() throws {
    #expect(try merged(twoConflicts, .mine, .mine) == "top\nm1\nmiddle\nend\n")
    #expect(try merged(twoConflicts, .theirs, .mine) == "top\nt1\nt2\nmiddle\nend\n")
    #expect(try merged(twoConflicts, .bothMineFirst, .theirs) == "top\nm1\nt1\nt2\nmiddle\nt3\nend\n")
    #expect(try merged(twoConflicts, .bothTheirsFirst, .bothMineFirst) == "top\nt1\nt2\nm1\nmiddle\nt3\nend\n")
    #expect(throws: ConflictEditorError.unresolved(1)) { try merged(twoConflicts, .mine, nil) }
    #expect(throws: ConflictEditorError.unresolved(2)) { try merged(twoConflicts, nil, nil) }
}

@Test func lineEndingsAreKeptByteForByte() throws {
    let crlf = twoConflicts.replacing("\n", with: "\r\n")
    #expect(try merged(crlf, .bothMineFirst, .theirs) == "top\r\nm1\r\nt1\r\nt2\r\nmiddle\r\nt3\r\nend\r\n")

    let mixed = "a\r\nb\n<<<<<<< HEAD\nx\n=======\nx\r\n>>>>>>> topic\nlone\rcr\nlast"
    #expect(try merged(mixed, .mine) == "a\r\nb\nx\nlone\rcr\nlast")
    #expect(try merged(mixed, .theirs) == "a\r\nb\nx\r\nlone\rcr\nlast")
    // Sides that differ only in their line ending must not look the same.
    let row = try #require(try document(mixed).rows([nil]).first { $0.conflict == 0 && !$0.isHeader })
    #expect(row.mine?.text == "x")
    #expect(row.theirs?.text == "x␍")
}

@Test func textThatIsNotUTF8AndAByteOrderMarkAreKept() throws {
    let latin1 = Data([0xEF, 0xBB, 0xBF]) + Data("caf\u{e9}\n<<<<<<< HEAD\n\u{fc}\n=======\n\u{df}\n>>>>>>> topic\n".unicodeScalars.map { UInt8($0.value) })
    let doc = try ConflictDocument(latin1)
    #expect(try doc.merged([.theirs]) == Data([0xEF, 0xBB, 0xBF, 0x63, 0x61, 0x66, 0xE9, 0x0A, 0xDF, 0x0A]))
    #expect(doc.text(2) == "ü")
}

@Test func baseOfDiff3MarkersNeverReachesTheResult() throws {
    let nested = """
    <<<<<<< HEAD
    mine
    ||||||| merged common ancestors
    <<<<<<<<< Temporary merge branch 1
    old1
    =========
    old2
    >>>>>>>>> Temporary merge branch 2
    =======
    theirs
    >>>>>>> topic

    """
    #expect(try merged(nested, .bothMineFirst) == "mine\ntheirs\n")
    // Rows line up after a diff3 conflict (C# counts the base lines, so the text below it disappears).
    let rows = try document(nested + "after\n").rows([.mine])
    #expect(rows.map { $0.result?.text } == [nil, "mine", "after"])
    #expect(rows.last?.mine?.number == 2)
}

@Test func linesThatOnlyLookLikeMarkersAreText() throws {
    // C# ends Mine at the heading's underline, so its last line goes to Theirs.
    let heading = "<<<<<<< HEAD\nTitle\n========\nmine\n=======\ntheirs\n>>>>>>> topic\nOther\n=======\n"
    #expect(try merged(heading, .mine) == "Title\n========\nmine\nOther\n=======\n")
    #expect(throws: ConflictEditorError.ambiguousSeparator(line: 1)) {
        try document("<<<<<<< HEAD\nTitle\n=======\nmine\n=======\ntheirs\n>>>>>>> topic\n")
    }
    let long = "<<<<<<<<<< HEAD\nTitle\n=======\n==========\ntheirs\n>>>>>>>>>> topic\n"
    #expect(try document(long, markerSize: 10).merged([.mine]) == Data("Title\n=======\n".utf8))
}

@Test(arguments: [
    "a\n<<<<<<< HEAD\nm\n=======\nt\n",
    "a\n<<<<<<< HEAD\nm\n>>>>>>> topic\n",
    "a\n<<<<<<< HEAD\nm\n<<<<<<< HEAD\n=======\nt\n>>>>>>> topic\n",
    "a\n>>>>>>> topic\n",
])
func incompleteMarkersAreRefused(text: String) {
    #expect(throws: ConflictEditorError.brokenMarkers(line: 2)) { try document(text) }
}

@Test func binaryAndUnconflictedFiles() throws {
    #expect(throws: ConflictEditorError.binary) { try ConflictDocument(Data([0x61, 0x00])) }
    #expect(try document("").merged([]).isEmpty)
    #expect(try merged("plain\n") == "plain\n")
}

@Test func panesAlwaysHaveTheSameRows() throws {
    let doc = try document(twoConflicts)
    let open = doc.rows([nil, nil])
    #expect(open.map(\.isHeader) == [false, true, false, false, false, true, false, false])
    #expect(open.compactMap(\.result?.text) == ["top", "middle", "end"])
    #expect(open.last?.mine?.number == 4)
    #expect(open.last?.theirs?.number == 6)
    let both = doc.rows([.bothTheirsFirst, .mine])
    #expect(both.compactMap(\.result).map(\.text) == ["top", "t1", "t2", "m1", "middle", "end"])
    #expect(both.compactMap(\.result).map(\.number) == Array(1...6))
    #expect(both.compactMap(\.result).map(\.side) == [nil, .theirs, .theirs, .mine, nil, nil])
}

@Test(arguments: [
    (ConflictResolution.mine, "top\nmine"), (.theirs, "top\ntheirs\n"),
    (.bothMineFirst, "top\nmine\ntheirs\n"), (.bothTheirsFirst, "top\ntheirs\nmine"),
])
func missingNewlineAtTheEndIsKept(resolution: ConflictResolution, expected: String) async throws {
    for crlf in [false, true] {
        func data(_ text: String) -> Data { Data((crlf ? text.replacing("\n", with: "\r\n") : text).utf8) }
        let (repo, change) = try await conflictRepo(
            base: data("top\nbase\n"), mine: data("top\nmine"), theirs: data("top\ntheirs\n")
        )
        defer { try? FileManager.default.removeItem(at: repo) }
        let doc = try await ConflictEditor.load(change.path, in: repo)
        try await ConflictEditor.saveAndStage(doc, resolutions: [resolution], change: change, in: repo)
        #expect(try Data(contentsOf: repo.appendingPathComponent("a.txt")) == data(expected))
    }
}

@Test func savingStagesTheExactPathAndKeepsPermissions() async throws {
    let path = "dir é/[id] a.sh"
    let (repo, change) = try await conflictRepo(
        path, base: nil, mine: Data("m\r\nsame\r\n".utf8), theirs: Data("t\r\nsame\r\n".utf8),
        config: ["merge.conflictStyle", "diff3"]
    )
    defer { try? FileManager.default.removeItem(at: repo) }
    let file = repo.appendingPathComponent(path)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    let other = repo.appendingPathComponent("dir é/i a.sh")
    try Data("untouched\n".utf8).write(to: other)

    let doc = try await ConflictEditor.load(path, in: repo)
    #expect(doc.regions.count == 1)
    try await ConflictEditor.saveAndStage(doc, resolutions: [.theirs], change: change, in: repo)

    #expect(try Data(contentsOf: file) == Data("t\r\nsame\r\n".utf8))
    #expect(try await Git.runCapture(["cat-file", "blob", ":0:\(path)"], in: repo).stdoutData == Data("t\r\nsame\r\n".utf8))
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    #expect(mode == 0o755)
    let after = try await status(repo)
    #expect(!after.contains { $0.isConflicted })
    #expect(after.first { $0.path == "dir é/i a.sh" }?.workTree == .untracked)
}

@Test func nothingIsWrittenWhenSavingIsRefused() async throws {
    let (repo, change) = try await conflictRepo(mine: Data("mine\n".utf8), theirs: Data("theirs\n".utf8))
    defer { try? FileManager.default.removeItem(at: repo) }
    let file = repo.appendingPathComponent("a.txt")
    let doc = try await ConflictEditor.load("a.txt", in: repo)
    let original = try Data(contentsOf: file)

    await #expect(throws: ConflictEditorError.unresolved(1)) {
        try await ConflictEditor.saveAndStage(doc, resolutions: [nil], change: change, in: repo)
    }
    #expect(try Data(contentsOf: file) == original)
    #expect(await ConflictEditor.isCurrent(doc, at: "a.txt", in: repo))

    let edited = original + Data("typed in another editor\n".utf8)
    try edited.write(to: file)
    #expect(await !ConflictEditor.isCurrent(doc, at: "a.txt", in: repo))
    await #expect(throws: ConflictEditorError.changedOnDisk) {
        try await ConflictEditor.saveAndStage(doc, resolutions: [.mine], change: change, in: repo)
    }
    #expect(try Data(contentsOf: file) == edited)

    // A link would make the editor write to another file.
    let target = repo.appendingPathComponent("target.txt")
    try original.write(to: target)
    try FileManager.default.removeItem(at: file)
    await #expect(throws: ConflictEditorError.notAFile) {
        try await ConflictEditor.saveAndStage(doc, resolutions: [.mine], change: change, in: repo)
    }
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
    await #expect(throws: ConflictEditorError.notAFile) { _ = try await ConflictEditor.load("a.txt", in: repo) }
    #expect(try Data(contentsOf: target) == original)
    #expect(try await status(repo).contains { $0.isConflicted })
}

@Test func savingCanBeTriedAgainAfterStagingFailed() async throws {
    let (repo, change) = try await conflictRepo(mine: Data("mine\n".utf8), theirs: Data("theirs\n".utf8))
    defer { try? FileManager.default.removeItem(at: repo) }
    let doc = try await ConflictEditor.load("a.txt", in: repo)
    let lock = repo.appendingPathComponent(".git/index.lock")
    try Data().write(to: lock)
    await #expect(throws: (any Error).self) {
        try await ConflictEditor.saveAndStage(doc, resolutions: [.theirs], change: change, in: repo)
    }
    try FileManager.default.removeItem(at: lock)
    try await ConflictEditor.saveAndStage(doc, resolutions: [.theirs], change: change, in: repo)
    #expect(try await !status(repo).contains { $0.isConflicted })
}

@Test func markerSizeAttributeIsRead() async throws {
    let (repo, change) = try await conflictRepo(mine: Data("mine\n".utf8), theirs: Data("theirs\n".utf8))
    defer { try? FileManager.default.removeItem(at: repo) }
    try Data("*.txt conflict-marker-size=12\n".utf8).write(to: repo.appendingPathComponent(".gitattributes"))
    _ = try await Git.run(["checkout", "--merge", "--", "a.txt"], in: repo)
    let doc = try await ConflictEditor.load(change.path, in: repo)
    #expect(try doc.merged([.mine]) == Data("mine\n".utf8))
}

@Test(arguments: [
    (["merge", "topic"], "main", "topic"),
    (["cherry-pick", "topic"], "main", "topic"),
    // Rebasing main onto topic: Mine is topic, Theirs is the commit of main being moved.
    (["rebase", "topic"], "topic", "main"),
    (["rebase", "--apply", "topic"], "topic", "main"),
])
func sidesNameTheRightCommits(operation: [String], mine: String, theirs: String) async throws {
    let (repo, change) = try await conflictRepo(
        mine: Data("main\n".utf8), theirs: Data("topic\n".utf8), operation: operation
    )
    defer { try? FileManager.default.removeItem(at: repo) }
    let labels = await ConflictCommand.sideLabels(in: repo)
    #expect(labels.mine == ConflictSideLabel(name: mine, subject: "\(mine) change"))
    #expect(labels.theirs == ConflictSideLabel(name: theirs, subject: "\(theirs) change"))
    // The label must match what "Mine" puts in the file.
    let doc = try await ConflictEditor.load(change.path, in: repo)
    #expect(try doc.merged([.mine]) == Data("\(mine)\n".utf8))
}

@Test func sidesOfARevertAndAStash() async throws {
    let (repo, _) = try await conflictRepo(mine: Data("main\n".utf8), theirs: Data("topic\n".utf8))
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["merge", "--abort"], in: repo)
    _ = try? await Git.run(["revert", "--no-edit", "topic"], in: repo)
    #expect(await ConflictCommand.sideLabels(in: repo).theirs.name == "topic")
    _ = try await Git.run(["revert", "--abort"], in: repo)

    let file = repo.appendingPathComponent("a.txt")
    try Data("stashed\n".utf8).write(to: file)
    _ = try await Git.run(["stash"], in: repo)
    try Data("later\n".utf8).write(to: file)
    _ = try await Git.run(["commit", "-am", "later"], in: repo)
    _ = try? await Git.run(["stash", "pop"], in: repo)
    let labels = await ConflictCommand.sideLabels(in: repo)
    #expect(labels.mine.name == "main")
    #expect(labels.theirs.name == "Stash or Patch")
}

@Test func singleLinesAreTakenFromBothSides() throws {
    let doc = try document(twoConflicts)  // m1 against t1, t2; then nothing against t3
    func toggle(_ offset: Int, _ side: ConflictSide, _ from: ConflictResolution?) -> ConflictResolution? {
        doc.toggling(offset, of: side, in: 0, from: from)
    }
    let second = toggle(1, .theirs, nil)
    #expect(second == .lines(mine: [], theirs: [1], theirsFirst: false))
    let mixed = try #require(toggle(0, .mine, second))
    #expect(try merged(twoConflicts, mixed, .theirs) == "top\nm1\nt2\nmiddle\nt3\nend\n")
    #expect(try merged(twoConflicts, mixed.swapped, .theirs) == "top\nt2\nm1\nmiddle\nt3\nend\n")

    let rows = doc.rows([mixed.swapped, nil]).filter { $0.conflict == 0 && !$0.isHeader }
    #expect(rows.compactMap(\.result?.text) == ["t2", "m1"])
    #expect(rows.compactMap(\.theirs?.isPicked) == [false, true])
    #expect(rows.compactMap(\.mine?.isPicked) == [true])

    // Whole sides get their own name, the order is kept, and no line left means unresolved.
    #expect(toggle(0, .theirs, mixed.swapped) == .bothTheirsFirst)
    #expect(toggle(0, .mine, .bothMineFirst) == .theirs)
    #expect(toggle(0, .mine, nil) == .mine)
    #expect(toggle(0, .mine, .mine) == nil)
    #expect(toggle(0, .theirs, .theirs) == second)
}

@Test func pickedLineKeepsItsNewlineUnlessItEndsItsSide() async throws {
    let (repo, change) = try await conflictRepo(
        base: Data("top\nbase\n".utf8), mine: Data("top\nm1\r\nm2".utf8), theirs: Data("top\nt1\nt2\n".utf8)
    )
    defer { try? FileManager.default.removeItem(at: repo) }
    let doc = try await ConflictEditor.load(change.path, in: repo)
    func merged(_ mine: Set<Int>, _ theirs: Set<Int>, theirsFirst: Bool) throws -> String {
        let resolution = ConflictResolution.lines(mine: mine, theirs: theirs, theirsFirst: theirsFirst)
        return String(decoding: try doc.merged([resolution]), as: UTF8.self)
    }
    #expect(try merged([0], [], theirsFirst: false) == "top\nm1\r\n")
    #expect(try merged([1], [], theirsFirst: false) == "top\nm2")
    #expect(try merged([1], [0], theirsFirst: false) == "top\nm2\nt1\n")
    #expect(try merged([1], [0], theirsFirst: true) == "top\nt1\nm2")
}
