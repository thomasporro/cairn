import Foundation
import Testing
@testable import GitCore

/// A repository on `main` with `a.txt` ("v1") and `b.txt`, and a `topic` branch that changes `a.txt`.
private struct StashRepo {
    let url: URL

    static func make() async throws -> StashRepo {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sg-stash-conflict-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let repo = StashRepo(url: url)
        try await repo.git("init", "--initial-branch=main")
        try await repo.git("config", "user.name", "Tester")
        try await repo.git("config", "user.email", "t@example.com")
        try repo.write("a.txt", "v1\n")
        try repo.write("b.txt", "b\n")
        try await repo.git("add", "-A")
        try await repo.git("commit", "-m", "init")
        try await repo.git("checkout", "-b", "topic")
        try repo.write("a.txt", "topic\n")
        try await repo.git("commit", "-am", "topic work")
        try await repo.git("checkout", "main")
        return repo
    }

    @discardableResult
    func git(_ args: String...) async throws -> String {
        try await Git.run(args, in: url)
    }

    /// Runs git and ignores its exit code, for commands expected to stop at a conflict.
    func gitAllowingFailure(_ args: String...) async throws {
        _ = try await Git.runCapture(args, in: url)
    }

    func write(_ path: String, _ text: String) throws {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func read(_ path: String) -> String? {
        try? String(contentsOf: url.appendingPathComponent(path), encoding: .utf8)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(path).path)
    }

    func stashes() async throws -> [Stash] {
        try await StashList.load(in: url)
    }

    func status() async throws -> String {
        try await git("status", "--porcelain")
    }

    func head() async throws -> String {
        try await git("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stashes a change to `a.txt` on main, moves to topic and pops it there: `a.txt` conflicts.
    func popWithConflict(message: String = "mine") async throws {
        try write("a.txt", "mine\n")
        try await git("stash", "push", "-m", message)
        try await git("checkout", "topic")
        try await gitAllowingFailure("stash", "pop", "--index")
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Parsing

@Test func theirBlobsKeepsOnlyStageThreeWithPathsAsIs() {
    let output = [
        "100644 1111111111111111111111111111111111111111 1\ta.txt",
        "100644 2222222222222222222222222222222222222222 2\ta.txt",
        "100644 3333333333333333333333333333333333333333 3\ta.txt",
        "100644 4444444444444444444444444444444444444444 2\tonly ours.txt",
        "100644 5555555555555555555555555555555555555555 3\tdir/with space\tand tab.txt",
        "garbage",
    ].joined(separator: "\0") + "\0"
    let blobs = StashConflict.theirBlobs(output)
    #expect(blobs.map(\.path) == ["a.txt", "dir/with space\tand tab.txt"])
    #expect(blobs.map(\.blob) == ["3333333333333333333333333333333333333333", "5555555555555555555555555555555555555555"])
    #expect(StashConflict.theirBlobs("").isEmpty)
}

@Test func sideNamesForStashConflictsNameTheBranchAndYourChanges() {
    #expect(ConflictSideNames.standard.name(.mine) == "Mine")
    #expect(ConflictSideNames.standard.name(.theirs) == "Theirs")
    #expect(ConflictSideNames.stash.name(.mine) == "Branch")
    #expect(ConflictSideNames.stash.name(.theirs) == "Your Changes")
}

// MARK: - Finding the stash

@Test func findsTheStashAPopConflictedWith() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try await repo.popWithConflict()

    let stashes = try await repo.stashes()
    #expect(stashes.count == 1)
    let found = try await StashConflict.find(among: stashes, in: repo.url)
    #expect(found?.sha == stashes[0].sha)
}

@Test func findsAnOlderStashAppliedByName() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "conflicting")
    try repo.write("b.txt", "unrelated\n")
    try await repo.git("stash", "push", "-m", "newer")
    try await repo.git("checkout", "topic")
    try await repo.gitAllowingFailure("stash", "apply", "stash@{1}")

    let stashes = try await repo.stashes()
    #expect(stashes.count == 2)
    let found = try await StashConflict.find(among: stashes, in: repo.url)
    #expect(found?.subject.hasSuffix("conflicting") == true)
    #expect(found?.sha == stashes[1].sha)
}

@Test func picksTheNewestOfTwoStashesWithTheSameCopy() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "older")
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "newer")
    try await repo.git("checkout", "topic")
    try await repo.gitAllowingFailure("stash", "apply", "stash@{1}")

    let stashes = try await repo.stashes()
    let found = try await StashConflict.find(among: stashes, in: repo.url)
    #expect(found?.sha == stashes[0].sha)
}

@Test func findsNothingOnceTheStashIsDropped() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("b.txt", "other\n")
    try await repo.git("stash", "push", "-m", "unrelated")
    try await repo.popWithConflict()
    #expect(try await repo.stashes().count == 2)
    try await repo.git("stash", "drop", "stash@{0}")

    let stashes = try await repo.stashes()
    #expect(stashes.count == 1)
    #expect(try await repo.status().contains("UU a.txt"))
    #expect(try await StashConflict.find(among: stashes, in: repo.url) == nil)
}

@Test func findsNothingWithoutConflictsOrStashes() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "clean")
    let stashes = try await repo.stashes()
    #expect(try await StashConflict.find(among: stashes, in: repo.url) == nil)
    #expect(try await StashConflict.find(among: [], in: repo.url) == nil)
}

@Test func aMergeConflictIsNotTakenForAStash() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    // The stash holds exactly topic's copy, which a merge of topic puts in stage 3 too.
    try repo.write("a.txt", "topic\n")
    try await repo.git("stash", "push", "-m", "same as topic")
    try repo.write("a.txt", "main side\n")
    try await repo.git("commit", "-am", "main work")
    try await repo.gitAllowingFailure("merge", "topic")

    #expect(InProgressCommand.detect(in: repo.url)?.operation == .merge)
    let stashes = try await repo.stashes()
    #expect(try await StashConflict.find(among: stashes, in: repo.url) == nil)
}

@Test func aResolvedConflictCanNoLongerBeTracedFromGit() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try await repo.popWithConflict()
    try repo.write("a.txt", "resolved\n")
    try await repo.git("add", "a.txt")

    // This is why the record exists: git forgets once the file is staged.
    #expect(try await StashConflict.find(among: try await repo.stashes(), in: repo.url) == nil)
}

@Test func checksOnlyTheSampleOfManyConflictedFiles() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    let count = StashConflict.sampleSize + 5
    for i in 0..<count { try repo.write("many/\(i).txt", "base\n") }
    try await repo.git("add", "-A")
    try await repo.git("commit", "-m", "many")
    try await repo.git("checkout", "topic")
    try await repo.git("merge", "main", "-m", "bring many")
    for i in 0..<count { try repo.write("many/\(i).txt", "topic\n") }
    try await repo.git("commit", "-am", "topic many")
    try await repo.git("checkout", "main")
    for i in 0..<count { try repo.write("many/\(i).txt", "mine\n") }
    try await repo.git("stash", "push", "-m", "many")
    try await repo.git("checkout", "topic")
    try await repo.gitAllowingFailure("stash", "pop")

    let stashes = try await repo.stashes()
    #expect(try await StashConflict.find(among: stashes, in: repo.url)?.sha == stashes[0].sha)
}

// MARK: - Record

@Test func recordFollowsFoundStashAndGoesStaleWhenHeadMovesOrStashIsGone() {
    let stash = Stash(name: "stash@{0}", sha: "s1", parents: ["p"], date: .now, message: "m")
    let other = Stash(name: "stash@{1}", sha: "s2", parents: ["p"], date: .now, message: "m")
    let record = StashConflictRecord(stashSHA: "s1", headSHA: "h1")

    #expect(StashConflictRecord.next(current: nil, found: stash, head: "h1", stashes: [stash]) == record)
    // A newly found stash replaces the old record.
    #expect(StashConflictRecord.next(current: record, found: other, head: "h2", stashes: [stash, other])
        == StashConflictRecord(stashSHA: "s2", headSHA: "h2"))
    // Kept after the conflicts are resolved, while HEAD and the stash stay.
    #expect(StashConflictRecord.next(current: record, found: nil, head: "h1", stashes: [other, stash]) == record)
    #expect(StashConflictRecord.next(current: record, found: nil, head: "h2", stashes: [stash]) == nil)
    #expect(StashConflictRecord.next(current: record, found: nil, head: "h1", stashes: [other]) == nil)
    #expect(StashConflictRecord.next(current: record, found: nil, head: nil, stashes: [stash]) == nil)
    #expect(StashConflictRecord.next(current: nil, found: nil, head: "h1", stashes: [stash]) == nil)
}

@Test func uiStateKeepsTheRecordAndLoadsOlderFilesWithoutIt() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("sg-uistate-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = RepoUIStateStore(fileURL: file)
    var state = RepoUIState()
    state.stashConflict = StashConflictRecord(stashSHA: "abc", headSHA: "def")
    try store.save(state, for: "/tmp/repo")
    #expect(store.load(for: "/tmp/repo").stashConflict == state.stashConflict)

    let old = Data(#"{"expandedNodes":[],"collapsedSections":["tags"]}"#.utf8)
    #expect(try JSONDecoder().decode(RepoUIState.self, from: old).stashConflict == nil)
}

// MARK: - Cancel Reapply

@Test func cancelReapplyLeavesTheCleanBranchAndKeepsTheStash() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    try repo.write("added.txt", "new file\n")
    try await repo.git("add", "added.txt")
    try await repo.git("rm", "-q", "b.txt")
    try await repo.git("stash", "push", "-m", "mine")
    let stashSHA = try await repo.stashes()[0].sha
    try await repo.git("checkout", "topic")
    try await repo.gitAllowingFailure("stash", "pop", "--index")
    #expect(try await repo.status().contains("UU a.txt"))
    try repo.write("untracked.txt", "keep me\n")

    let stash = try #require(try await repo.stashes().first)
    try await StashConflict.cancelReapply(stash, in: repo.url)

    #expect(try await repo.status() == "?? untracked.txt\n")
    #expect(repo.read("a.txt") == "topic\n")
    #expect(repo.read("b.txt") == "b\n")
    #expect(!repo.exists("added.txt"))
    #expect(repo.read("untracked.txt") == "keep me\n")
    #expect(try await repo.stashes().map(\.sha) == [stashSHA])
    #expect(try await repo.git("rev-parse", "--abbrev-ref", "HEAD") == "topic\n")

    // The stash still brings the same changes back.
    try await repo.gitAllowingFailure("stash", "pop", "--index")
    #expect(try await repo.status().contains("UU a.txt"))
    #expect(repo.read("added.txt") == "new file\n")
}

@Test func cancelReapplyLeavesFilesOutsideTheStashAlone() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "mine")
    try await repo.git("checkout", "topic")
    // Changes git lets a stash apply over, because the stash does not touch them.
    try repo.write("b.txt", "edited before apply\n")
    try repo.write("staged.txt", "staged\n")
    try await repo.git("add", "staged.txt")
    try await repo.gitAllowingFailure("stash", "apply")
    #expect(try await repo.status().contains("UU a.txt"))

    try await StashConflict.cancelReapply(try #require(try await repo.stashes().first), in: repo.url)

    #expect(repo.read("a.txt") == "topic\n")
    #expect(repo.read("b.txt") == "edited before apply\n")
    let status = try await repo.status()
    #expect(status.contains(" M b.txt"))
    #expect(status.contains("A  staged.txt"))
    #expect(!status.contains("a.txt"))
}

@Test func cancelReapplyTakesPathsLiterallyAndSkipsOnesGitDoesNotKnow() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("i.txt", "i base\n")
    try repo.write("[i].txt", "glob base\n")
    try repo.write("gone.txt", "gone\n")
    try await repo.git("add", "-A")
    try await repo.git("commit", "-m", "more files")
    try await repo.git("checkout", "topic")
    try await repo.git("merge", "main", "-m", "bring files")
    try await repo.git("rm", "-q", "gone.txt")
    try await repo.git("commit", "-m", "topic deletes gone")
    try await repo.git("checkout", "main")

    try repo.write("a.txt", "mine\n")
    try repo.write("[i].txt", "glob mine\n")
    try await repo.git("rm", "-q", "gone.txt")
    try await repo.git("stash", "push", "-m", "mine")
    try await repo.git("checkout", "topic")
    try repo.write("i.txt", "i edited\n")
    try await repo.gitAllowingFailure("stash", "apply")
    #expect(try await repo.status().contains("UU a.txt"))

    // gone.txt is in neither HEAD nor the index, so `restore` would fail if it were passed.
    try await StashConflict.cancelReapply(try #require(try await repo.stashes().first), in: repo.url)

    #expect(repo.read("[i].txt") == "glob base\n")
    #expect(repo.read("i.txt") == "i edited\n")
    #expect(repo.read("a.txt") == "topic\n")
    #expect(try await repo.status() == " M i.txt\n")
}

@Test func stashPathsIncludeIndexAndWorkingTreeButNotUntracked() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "staged then reverted\n")
    try await repo.git("add", "a.txt")
    try repo.write("a.txt", "v1\n")
    try repo.write("b.txt", "worktree\n")
    try repo.write("untracked.txt", "u\n")
    try await repo.git("stash", "push", "--include-untracked", "-m", "all")
    let stash = try #require(try await repo.stashes().first)
    #expect(try await StashConflict.paths(of: stash, in: repo.url) == ["a.txt", "b.txt"])
}

// MARK: - Auto stash

@Test func autoStashConflictRecordsTheKeptStashAndNewHead() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("a.txt", "mine\n")
    do {
        try await CheckoutCommand.checkoutBranch("topic", localChangesAction: .stashAndReapply, in: repo.url)
        Issue.record("Expected AutoStashConflict")
    } catch let conflict as AutoStashConflict {
        let stashes = try await repo.stashes()
        #expect(conflict.record == StashConflictRecord(stashSHA: stashes[0].sha, headSHA: try await repo.head()))
        #expect(stashes[0].subject.contains("CHECKOUT_AUTO_STASH"))
        #expect(conflict.gitMessage.contains("Index was not unstashed"))
        #expect(try await StashConflict.find(among: stashes, in: repo.url)?.sha == stashes[0].sha)
    }
}

@Test func autoStashWithoutConflictLeavesNoStash() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try repo.write("b.txt", "mine\n")
    try await CheckoutCommand.checkoutBranch("topic", localChangesAction: .stashAndReapply, in: repo.url)
    #expect(try await repo.stashes().isEmpty)
    #expect(repo.read("b.txt") == "mine\n")
}

// MARK: - Standard input

@Test func gitReadsLargeInputWithoutBlocking() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    let head = try await repo.head()
    // Well past a pipe buffer both ways.
    let lines = Array(repeating: "\(head):a.txt", count: 20_000)
    let output = try await Git.run(["cat-file", "--batch-check=%(objecttype)"], in: repo.url,
                                   input: lines.joined(separator: "\n") + "\n")
    #expect(output.split(separator: "\n").count == 20_000)
    #expect(Set(output.split(separator: "\n")) == ["blob"])
}

@Test func gitThatIgnoresItsInputDoesNotStopTheApp() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    let big = String(repeating: "x", count: 4 * 1024 * 1024)
    let output = try await Git.run(["rev-parse", "HEAD"], in: repo.url, input: big)
    #expect(output.trimmingCharacters(in: .whitespacesAndNewlines) == (try await repo.head()))
}

@Test func aNewerStashMatchingOnlySomeFilesIsNotTaken() async throws {
    let repo = try await StashRepo.make()
    defer { repo.remove() }
    try await repo.git("checkout", "topic")
    try repo.write("b.txt", "topic b\n")
    try await repo.git("commit", "-am", "topic b")
    try await repo.git("checkout", "main")

    try repo.write("a.txt", "mine\n")
    try repo.write("b.txt", "mine b\n")
    try await repo.git("stash", "push", "-m", "both")
    try repo.write("a.txt", "mine\n")
    try await repo.git("stash", "push", "-m", "only a")
    try await repo.git("checkout", "topic")
    try await repo.gitAllowingFailure("stash", "apply", "stash@{1}")
    let status = try await repo.status()
    #expect(status.contains("UU a.txt") && status.contains("UU b.txt"))

    let stashes = try await repo.stashes()
    #expect(try await StashConflict.find(among: stashes, in: repo.url)?.sha == stashes[1].sha)
}
