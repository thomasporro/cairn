import Foundation
import Testing
@testable import GitCore

private let rows = ["e", "d", "c", "b", "a"]

private func commit(_ sha: String, parents: [String], subject: String = "", merged: Bool = false) -> Commit {
    Commit(
        sha: sha, parents: parents, refs: [], author: "A", email: "a@b", date: .now,
        subject: subject.isEmpty ? "Subject \(sha)" : subject, isMerged: merged
    )
}

@Test func commitSelectionTogglesAndExtends() {
    var selection = CommitSelection("d")
    #expect(selection.contains("d") && selection.several.isEmpty)
    selection.toggle("d", in: rows)
    #expect(selection == CommitSelection("d"), "the last commit stays selected")

    selection.toggle("a", in: rows)
    #expect(selection.several == ["d", "a"] && selection.lead == "a")
    selection.extend(to: "c", in: rows)
    #expect(selection.several == ["a", "b", "c"] && selection.lead == "c")
    selection.extend(to: "e", in: rows)
    #expect(selection.several == Set(rows), "the range still starts at the last Command-click")
    selection.toggle("e", in: rows)
    #expect(selection.several == ["a", "b", "c", "d"] && selection.lead == "d")

    var none = CommitSelection()
    none.extend(to: "b", in: rows)
    #expect(none == CommitSelection("b"))
}

@Test func commitSelectionKeepsWhatAReloadStillHas() {
    var selection = CommitSelection("a")
    selection.toggle("c", in: rows)
    selection.toggle("e", in: rows)
    let same = selection
    selection.keep(only: ["e": 0, "c": 1, "a": 2, "new": 3])
    #expect(selection == same)
    selection.keep(only: ["c": 0, "a": 1])
    #expect(selection.several == ["c", "a"] && selection.lead == "c")
    selection.keep(only: ["a": 0])
    #expect(selection == CommitSelection("a"))
    selection.keep(only: [:])
    #expect(selection == CommitSelection())
}

@Test func commitBatchOffersCherryPickAndMergeLikeSourceGit() {
    let merge = commit("m", parents: ["x", "y"])
    let plain = commit("p", parents: ["x"])
    let merged = commit("q", parents: ["x"], merged: true)
    #expect(CommitBatch([plain, merged]).canCherryPick)
    #expect(!CommitBatch([plain, merge]).canCherryPick)
    #expect(CommitBatch([plain, merge]).canMerge)
    #expect(!CommitBatch([plain, merged]).canMerge)
    #expect(CommitBatch([plain, merged]).oldestFirst.map(\.sha) == ["q", "p"])
    #expect(CommitBatch([plain, merged]).shas == "p\nq")
    #expect(CommitBatch([plain, merged]).subjects == "Subject p\nSubject q")
    #expect(CommitBatch([plain, merged]).shasAndSubjects == "p - Subject p\nq - Subject q")
    #expect(CommitBatch([plain, merged]).combinedCherryPickMessage == """
    Subject q
    Subject p

    (cherry picked from commit q)
    (cherry picked from commit p)
    """)
    #expect(CommitBatch([
        commit("2", parents: [], subject: "Fix: a/b [x]\tnow"), commit("1", parents: [], subject: String(repeating: "é", count: 60)),
    ]).patches.map(\.fileName) == ["0001-\(String(repeating: "é", count: 48)).patch", "0002-Fix-ab-x-now.patch"])
}

@Test func squashNeedsAnUnbrokenRunBelowHead() {
    // head 5 - 4 - 3 - m(2, side) - 2 - 1
    let history = [
        commit("5", parents: ["4"], merged: true), commit("4", parents: ["3"], merged: true),
        commit("other", parents: ["2"]), commit("3", parents: ["m"], merged: true),
        commit("m", parents: ["2", "side"], merged: true), commit("side", parents: ["1"], merged: true),
        commit("2", parents: ["1"], merged: true), commit("1", parents: [], merged: true),
    ]
    let index = Dictionary(uniqueKeysWithValues: history.enumerated().map { ($1.sha, $0) })
    func base(_ shas: String...) -> String? {
        CommitBatch(shas.map { history[index[$0]!] }).squashBase(in: history, index: index, head: "5")?.sha
    }
    #expect(base("5", "4") == "3")
    #expect(base("4", "3") == "m", "a commit between them and HEAD is fine")
    #expect(base("5", "4", "3") == "m")
    #expect(base("5") == nil)
    #expect(base("5", "3") == nil, "a gap")
    #expect(base("3", "m") == nil, "a merge")
    #expect(base("2", "1") == nil, "a merge above would be flattened")
    #expect(base("4", "other") == nil, "another branch")
    let line = [commit("2", parents: ["1"]), commit("1", parents: [])]
    #expect(CommitBatch(line).squashBase(in: line, index: ["2": 0, "1": 1], head: "2") == nil, "no parent to rebase onto")
}

@Test func mergeSeveralArgsMatchCSharp() {
    #expect(MergeCommand.args(sources: ["a", "b"], strategy: .automatic, commits: true) == ["merge", "--progress", "--no-edit", "a", "b"])
    #expect(MergeCommand.args(sources: ["a", "b"], strategy: .octopus, commits: false)
        == ["merge", "--progress", "--no-edit", "--strategy=octopus", "--no-commit", "a", "b"])
    let tip = commit("t", parents: [])
    let remote = Branch(ref: "refs/remotes/origin/x", name: "origin/x", isRemote: true, head: "t")
    let local = Branch(ref: "refs/heads/x", name: "x", isRemote: false, head: "t")
    #expect(MergeCommand.sourceName(for: tip, branches: [remote, local], tags: []) == "x")
    #expect(MergeCommand.sourceName(for: tip, branches: [remote], tags: []) == "origin/x")
    #expect(MergeCommand.sourceName(for: tip, branches: [], tags: []) == "t")
}

@Test func severalCommitsWorkInARealRepository() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-batch-\(UUID().uuidString)")
    let folder = repo.appendingPathComponent("patches")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func git(_ args: String...) async throws { _ = try await Git.run(args, in: repo) }
    func log(_ range: String) async throws -> [Commit] {
        let out = try await Git.run(["log", "--topo-order", "--format=%H %P|%s", range], in: repo)
        return out.split(separator: "\n").map { line in
            let parts = line.split(separator: "|", maxSplits: 1)
            let shas = parts[0].split(separator: " ").map(String.init)
            return commit(shas[0], parents: Array(shas.dropFirst()), subject: String(parts[1]))
        }
    }
    try await git("init", "-b", "main")
    try await git("config", "user.name", "Test User")
    try await git("config", "user.email", "test@example.com")
    try await git("config", "commit.gpgsign", "false")
    try await git("commit", "--allow-empty", "-m", "Base")
    try await git("checkout", "-b", "work")
    // Each builds on the one before, so a wrong order conflicts.
    for (i, message) in ["One\n\nBody of one", "Two", "fixup! One"].enumerated() {
        try (0...i).map { "\($0)\n" }.joined().write(to: repo.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
        try await git("add", "f.txt")
        try await git("commit", "-m", message)
    }
    let batch = CommitBatch(try await log("main..work"))
    #expect(try await batch.messages(in: repo) == "fixup! One\n-----\nTwo\n-----\nOne\n\nBody of one")

    try await batch.savePatches(to: folder, in: repo)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(files == ["0001-One.patch", "0002-Two.patch", "0003-fixup!-One.patch"])
    try await git("checkout", "-b", "patched", "main")
    _ = try await Git.run(["am"] + files.map { "patches/\($0)" }, in: repo)

    try await git("checkout", "-b", "picked", "main")
    try await CherryPickCommand.run(commits: batch.oldestFirst.map(\.sha), in: repo)
    #expect(try await log("main..picked").map(\.subject) == ["fixup! One", "Two", "One"])

    // Only the two newest: the fixup! must not move away from where it is.
    let newest = CommitBatch(Array(try await log("main..picked").prefix(2)))
    let base = newest.commits[1].parents[0]
    var items = try await InteractiveRebaseCommand.loadCommits(onto: base, autosquash: false, in: repo)
    InteractiveRebaseCommand.squash(Set(newest.commits.map(\.sha)), in: &items)
    #expect(items.map(\.action) == [.squash, .pick])

    try await git("checkout", "-b", "side", "main")
    try await git("commit", "--allow-empty", "-m", "Side")
    try await git("checkout", "-b", "target", "main")
    try await git("commit", "--allow-empty", "-m", "Target")
    _ = try await Git.run(MergeCommand.args(sources: ["work", "side"], strategy: .automatic, commits: true), in: repo)
    #expect(try await log("-1").first?.parents.count == 3)
}
