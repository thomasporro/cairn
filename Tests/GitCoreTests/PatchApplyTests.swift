import Foundation
import Testing
@testable import GitCore

@Test func partialPatchAppliesWithGitApplyCachedForAddedDeletedMixedAndMultiHunk() async throws {
    let repo = FileManager.default.temporaryDirectory
        .appendingPathComponent("cairn-patch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)

    // Create a 20-line file so edits near top and bottom produce two separate hunks
    let baseLines = (1...20).map { "line \($0)" }
    let fileURL = repo.appendingPathComponent("sample.txt")
    try (baseLines.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)

    // Modify hunk 1 (delete line 2, add two lines after line 3) and hunk 2 (modify line 19)
    var edited = baseLines
    edited.remove(at: 1) // delete "line 2"
    edited.insert("added A", at: 2)
    edited.insert("added B", at: 3)
    edited[edited.count - 2] = "line 19 edited"
    try (edited.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)

    let change = LocalChange(index: .none, workTree: .modified, path: "sample.txt")

    // 1. Stage ONLY the added line "added A" (added-only partial selection)
    let diff1 = await TextDiffCommand.load(for: .local(change, isStaged: false), in: repo)
    let text1 = try #require(diff1.textDiff)
    let hunks1 = PatchGenerator.hunks(in: text1)
    #expect(hunks1.count == 2)
    let addedAIndex = try #require(text1.lines.firstIndex(where: { $0.type == .added && $0.content == "added A" }))
    let patchAdd = try #require(PatchGenerator.generate(path: "sample.txt", diff: text1, selectedLineIndices: [addedAIndex], revert: false))
    try await ApplyCommand.apply(patch: patchAdd, mode: .stage, in: repo)

    let stagedAfterAdd = try await Git.run(["show", ":sample.txt"], in: repo)
    let stagedAfterAddLines = stagedAfterAdd.split(separator: "\n")
    #expect(stagedAfterAddLines.contains("added A"))
    #expect(!stagedAfterAddLines.contains("added B"))
    #expect(stagedAfterAddLines.contains("line 2")) // deletion not staged yet

    // 2. Stage ONLY the deleted line "line 2" (deleted-only partial selection)
    let diff2 = await TextDiffCommand.load(for: .local(change, isStaged: false), in: repo)
    let text2 = try #require(diff2.textDiff)
    let del2Index = try #require(text2.lines.firstIndex(where: { $0.type == .deleted && $0.content == "line 2" }))
    let patchDel = try #require(PatchGenerator.generate(path: "sample.txt", diff: text2, selectedLineIndices: [del2Index], revert: false))
    try await ApplyCommand.apply(patch: patchDel, mode: .stage, in: repo)

    let stagedAfterDelLines = try await Git.run(["show", ":sample.txt"], in: repo).split(separator: "\n")
    #expect(!stagedAfterDelLines.contains("line 2"))
    #expect(stagedAfterDelLines.contains("added A"))
    #expect(!stagedAfterDelLines.contains("added B"))

    // 3. Stage mixed (delete + add) in Hunk 2 ONLY (line 19 -> line 19 edited)
    let diff3 = await TextDiffCommand.load(for: .local(change, isStaged: false), in: repo)
    let text3 = try #require(diff3.textDiff)
    let hunks3 = PatchGenerator.hunks(in: text3)
    #expect(hunks3.count == 2)
    let hunk2Patch = try #require(PatchGenerator.generate(path: "sample.txt", diff: text3, selectedLineIndices: hunks3[1].changedLineIndices, revert: false))
    try await ApplyCommand.apply(patch: hunk2Patch, mode: .stage, in: repo)

    let stagedAfterHunk2 = try await Git.run(["show", ":sample.txt"], in: repo)
    #expect(stagedAfterHunk2.contains("line 19 edited"))
    #expect(!stagedAfterHunk2.contains("added B"))

    // 4. Unstage Hunk 2 (--cached --reverse)
    let stagedChange = LocalChange(index: .modified, workTree: .modified, path: "sample.txt")
    let stagedDiff = await TextDiffCommand.load(for: .local(stagedChange, isStaged: true), in: repo)
    let stagedText = try #require(stagedDiff.textDiff)
    let stagedHunks = PatchGenerator.hunks(in: stagedText)
    let unstagePatch = try #require(PatchGenerator.generate(path: "sample.txt", diff: stagedText, selectedLineIndices: stagedHunks.last!.changedLineIndices, revert: true))
    try await ApplyCommand.apply(patch: unstagePatch, mode: .unstage, in: repo)

    let stagedAfterUnstage = try await Git.run(["show", ":sample.txt"], in: repo)
    #expect(!stagedAfterUnstage.contains("line 19 edited"))
    #expect(stagedAfterUnstage.contains("line 19"))

    // 5. Discard remaining unstaged "added B" line (--reverse)
    let diff4 = await TextDiffCommand.load(for: .local(change, isStaged: false), in: repo)
    let text4 = try #require(diff4.textDiff)
    let addedBIndex = try #require(text4.lines.firstIndex(where: { $0.type == .added && $0.content == "added B" }))
    let discardPatch = try #require(PatchGenerator.generate(path: "sample.txt", diff: text4, selectedLineIndices: [addedBIndex], revert: true))
    try await ApplyCommand.apply(patch: discardPatch, mode: .discard, in: repo)

    let workingAfterDiscard = try String(contentsOf: fileURL, encoding: .utf8)
    #expect(!workingAfterDiscard.contains("added B"))
    #expect(workingAfterDiscard.contains("added A"))
}

/// Partial staging must copy CRLF endings and non-UTF-8 bytes exactly.
@Test func partialStagingKeepsRawBytes() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("raw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    _ = try await Git.run(["config", "core.autocrlf", "false"], in: repo)
    let file = repo.appendingPathComponent("a.txt")
    try Data("one\r\ntwo\r\n".utf8).write(to: file)
    _ = try await Git.run(["add", "a.txt"], in: repo)
    try (Data("one\r\n".utf8) + Data([0xE9, 0x0D, 0x0A]) + Data("two\r\nthree\r\n".utf8)).write(to: file)

    let change = LocalChange(index: .none, workTree: .modified, path: "a.txt")
    let diff = try #require(await TextDiffCommand.load(for: .local(change, isStaged: false), in: repo).textDiff)
    #expect(diff.addedLines == 2)
    let first = try #require(diff.lines.firstIndex { $0.type == .added })
    let patch = try #require(PatchGenerator.generate(path: "a.txt", diff: diff, selectedLineIndices: [first], revert: false))
    try await ApplyCommand.apply(patch: patch, mode: .stage, in: repo)

    let staged = try await Git.runCapture(["cat-file", "blob", ":a.txt"], in: repo).stdoutData
    #expect(staged == Data("one\r\n".utf8) + Data([0xE9, 0x0D, 0x0A]) + Data("two\r\n".utf8))
}

/// Every mode, with whole hunks and single lines, on a file that mixes CRLF and LF.
@Test(arguments: [true, false])
func hunkAndLinePatchesKeepMixedLineEndings(wholeHunk: Bool) async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("crlf-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    _ = try await Git.run(["config", "core.autocrlf", "false"], in: repo)
    let file = repo.appendingPathComponent("a.txt")
    let old = Data("one\r\nsame\nending\nlast\r\nend\n".utf8)
    // "ending" changes only from LF to CRLF.
    let new = Data("ONE\r\nsame\nending\r\nlast\r\nEND\n".utf8)
    try old.write(to: file)
    _ = try await Git.run(["add", "a.txt"], in: repo)
    try new.write(to: file)

    func apply(_ mode: PatchApplyMode) async throws {
        let staged = mode == .unstage
        let change = LocalChange(index: staged ? .modified : .none, workTree: staged ? .none : .modified, path: "a.txt")
        // Line by line, the diff is read again after each step, as the app does.
        var steps = 0
        while let diff = await TextDiffCommand.load(for: .local(change, isStaged: staged), in: repo).textDiff {
            let all = PatchGenerator.hunks(in: diff).reduce(into: Set<Int>()) { $0.formUnion($1.changedLineIndices) }
            guard let first = all.min() else { break }
            steps += 1
            try #require(steps < 10, "\(mode): a patch changed nothing")
            try await ApplyCommand.apply(lines: wholeHunk ? all : [first], of: change, diff: diff, mode: mode, in: repo)
        }
    }
    func index() async throws -> Data { try await Git.runCapture(["cat-file", "blob", ":a.txt"], in: repo).stdoutData }

    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "base"], in: repo)
    try await apply(.stage)
    #expect(try await index() == new)
    try await apply(.unstage)
    #expect(try await index() == old)
    #expect(try Data(contentsOf: file) == new)
    try await apply(.discard)
    #expect(try Data(contentsOf: file) == old)
}

/// Taking only one half of a changed last line keeps both lines; neither version ends with a newline.
@Test func halfOfAChangedLastLineIsNotJoinedWithTheOther() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("nonl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init", "-q"], in: repo)
    let file = repo.appendingPathComponent("a.txt")
    try Data("a\nend".utf8).write(to: file)
    _ = try await Git.run(["add", "a.txt"], in: repo)
    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "base"], in: repo)
    try Data("a\nEND".utf8).write(to: file)

    func apply(_ type: TextDiffLineType, _ mode: PatchApplyMode) async throws {
        let staged = mode == .unstage
        let change = LocalChange(index: staged ? .modified : .none, workTree: staged ? .none : .modified, path: "a.txt")
        let diff = try #require(await TextDiffCommand.load(for: .local(change, isStaged: staged), in: repo).textDiff)
        let line = try #require(diff.lines.firstIndex { $0.type == type })
        try await ApplyCommand.apply(lines: [line], of: change, diff: diff, mode: mode, in: repo)
    }
    try await apply(.added, .stage)
    #expect(try await Git.run(["show", ":a.txt"], in: repo) == "a\nend\nEND")
    _ = try await Git.run(["add", "a.txt"], in: repo)
    try await apply(.deleted, .unstage)
    #expect(try await Git.run(["show", ":a.txt"], in: repo) == "a\nend\nEND")
    _ = try await Git.run(["reset", "-q"], in: repo)
    try await apply(.deleted, .discard)
    #expect(try String(contentsOf: file, encoding: .utf8) == "a\nend\nEND")
}
