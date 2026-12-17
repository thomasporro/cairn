import Foundation
import Testing
@testable import GitCore

private let sizes = [4, 5, 7, 12, 40, DiffContext.allLines]

/// Changes at both ends of the file, 8 and 9 lines apart, far apart, and none of the last lines has a newline.
private func makeRepo() async throws -> (repo: URL, old: String, new: String) {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("context-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    _ = try await Git.run(["init", "-q"], in: repo)
    _ = try await Git.run(["config", "core.autocrlf", "false"], in: repo)
    var lines = (1...120).map { "line \($0)" }
    let old = lines.joined(separator: "\n")
    try Data(old.utf8).write(to: repo.appendingPathComponent("a.txt"))
    _ = try await Git.run(["add", "a.txt"], in: repo)
    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "base"], in: repo)
    lines[0] = "LINE 1"
    lines[19] = "LINE 20"          // 8 unchanged lines, then 29: one hunk
    lines[28] = "LINE 29\nadded"
    lines.remove(at: 38)           // 9 unchanged lines after 29: a hunk of its own
    lines[78] = "LINE 80"
    lines[lines.count - 1] = "LAST"
    let new = lines.joined(separator: "\n")
    try Data(new.utf8).write(to: repo.appendingPathComponent("a.txt"))
    return (repo, old, new)
}

private func change(staged: Bool) -> LocalChange {
    LocalChange(index: staged ? .modified : .none, workTree: staged ? .none : .modified, path: "a.txt")
}

private func load(_ repo: URL, staged: Bool, _ size: Int) async throws -> TextDiff {
    try #require(await TextDiffCommand.load(for: .local(change(staged: staged), isStaged: staged), in: repo, contextLines: size).textDiff)
}

/// The changed lines of a set, the same whatever the context size.
private func describe(_ indices: Set<Int>, in diff: TextDiff) -> [String] {
    indices.sorted().map { "\(diff.lines[$0].type) \(diff.lines[$0].oldLineNumber) \(diff.lines[$0].newLineNumber)" }
}

@Test func contextStepsByOneAndNeverBelowFour() {
    #expect(DiffContext.stepped(4, by: 1) == 5)
    #expect(DiffContext.stepped(5, by: -1) == 4)
    #expect(DiffContext.stepped(4, by: -1) == 4)
}

@Test func showAllLinesIsRemembered() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("context-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = PreferencesStore(fileURL: file)
    #expect(!store.load().showsAllDiffLines)
    var preferences = AppPreferences()
    preferences.showsAllDiffLines = true
    try store.save(preferences)
    #expect(store.load().showsAllDiffLines)
}

@Test func hunksAreTheSameAtEveryContextSize() async throws {
    let (repo, _, new) = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    let reference = try await load(repo, staged: false, 4)
    let hunks = PatchGenerator.hunks(in: reference).map { describe($0.changedLineIndices, in: reference) }
    #expect(hunks.count == 5)
    for size in sizes {
        let diff = try await load(repo, staged: false, size)
        #expect(PatchGenerator.hunks(in: diff).map { describe($0.changedLineIndices, in: diff) } == hunks, "\(size)")
        #expect(diff.lines.enumerated().allSatisfy { $0.offset == $0.element.id })
        for hunk in PatchGenerator.hunks(in: diff) {
            let body = diff.lines[(hunk.indicatorIndex + 1)...hunk.endIndex]
            let old = body.filter { $0.type != .added }, added = body.filter { $0.type != .deleted }
            let header = "@@ -\(old[old.startIndex].oldLineNumber),\(old.count) +\(added[added.startIndex].newLineNumber),\(added.count) @@"
            #expect(diff.lines[hunk.indicatorIndex].content.hasPrefix(header), "\(size)")
        }
    }
    let whole = try await load(repo, staged: false, DiffContext.allLines)
    let shown = whole.lines.filter { $0.type == .normal || $0.type == .added }.map(\.content).joined(separator: "\n")
    #expect(shown == new)
}

/// Every hunk and every line on its own, in every mode, against the result with 4 lines of context.
@Test(arguments: [PatchApplyMode.stage, .unstage, .discard])
func patchesGiveTheSameResultAtEveryContextSize(mode: PatchApplyMode) async throws {
    let (repo, old, new) = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    let file = repo.appendingPathComponent("a.txt")
    let staged = mode == .unstage

    func results(_ size: Int) async throws -> [Data] {
        func reset() async throws {
            _ = try await Git.run(["reset", "-q"], in: repo)
            try Data(new.utf8).write(to: file)
            if staged { _ = try await Git.run(["add", "a.txt"], in: repo) }
        }
        try await reset()
        let diff = try await load(repo, staged: staged, size)
        let hunks = PatchGenerator.hunks(in: diff).map(\.changedLineIndices)
        let all = hunks.reduce(into: Set<Int>()) { $0.formUnion($1) }
        // Hunks, lines, two hunks at once, and everything.
        let picks = hunks + all.sorted().map { [$0] } + [hunks[1].union(hunks[2]), all]
        var out: [Data] = []
        for pick in picks {
            try await reset()
            try await ApplyCommand.apply(lines: pick, of: change(staged: staged), diff: diff, mode: mode, in: repo)
            out.append(mode == .discard
                ? try Data(contentsOf: file)
                : try await Git.runCapture(["cat-file", "blob", ":a.txt"], in: repo).stdoutData)
        }
        return out
    }
    let reference = try await results(4)
    #expect(reference.last == Data((mode == .stage ? new : old).utf8))
    for size in sizes.dropFirst() {
        #expect(try await results(size) == reference, "\(mode) with \(size) lines")
    }
}

@Test func firstChangeOnScreenKeepsItsPlace() async throws {
    let (repo, _, _) = try await makeRepo()
    defer { try? FileManager.default.removeItem(at: repo) }
    let few = try await load(repo, staged: false, 4), all = try await load(repo, staged: false, DiffContext.allLines)
    for sideBySide in [false, true] {
        func rows(_ diff: TextDiff) -> [DiffRowKey] {
            sideBySide ? diff.sideBySideRows().map(DiffRowKey.init) : diff.lines.map(DiffRowKey.init)
        }
        let before = rows(few), after = rows(all)
        let line80 = try #require(before.firstIndex { $0.old == 80 && $0.isChange })
        let top = try #require(DiffPlace.topRow(from: before, visible: (line80 - 3)...(line80 + 10), to: after))
        #expect(after[top + 3] == before[line80])
        let back = DiffPlace.topRow(from: after, visible: top...(top + 13), to: before)
        #expect(back == line80 - 3)
        // Between two changes: the line on top goes away, so the nearest change comes into view.
        let gap = try #require(after.firstIndex { $0.old == 66 })
        let near = try #require(DiffPlace.topRow(from: after, visible: gap...(gap + 5), to: before))
        #expect((near...(near + 5)).contains { before[$0].isChange && (before[$0].old == 80 || before[$0].new == 80) })
    }
    #expect(DiffPlace.topRow(from: [], visible: 0...3, to: []) == nil)
}
