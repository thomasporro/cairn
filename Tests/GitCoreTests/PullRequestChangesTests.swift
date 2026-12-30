import Foundation
import Testing
@testable import GitCore

/// A server with one pull request, and a clone that knows nothing of it.
private struct Server {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pr-changes-\(UUID().uuidString)")
    var server: URL { root.appendingPathComponent("server") }
    var clone: URL { root.appendingPathComponent("clone") }

    init() async throws {
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main")
        try write("a.txt", "one\n")
        try write("old.txt", String(repeating: "same\n", count: 20))
        try write(".gitattributes", "*.lock linguist-generated\n")
        try await commit("base")
        _ = try await Git.run(["clone", "-q", server.path, clone.path], in: root)
        try await git("switch", "-q", "-c", "feature")
        try write("a.txt", "one\ntwo\n")
        try write("x.lock", "1\n")
        try await commit("first")
        try await git("mv", "old.txt", "new.txt")
        try await commit("second")
        try await git("update-ref", "refs/pull/7/head", "feature")
        // The target goes on, which is no change of the pull request.
        try await git("switch", "-q", "main")
        try write("b.txt", "main\n")
        try await commit("on main")
    }

    @discardableResult func git(_ args: String..., in repo: URL? = nil) async throws -> String {
        try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com"] + args, in: repo ?? server).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func write(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: server.appendingPathComponent(path)) }
    func commit(_ message: String) async throws {
        try await git("add", "-A")
        try await git("commit", "-q", "-m", message)
    }
    func sha(_ revision: String) async throws -> String { try await git("rev-parse", revision) }

    func pullRequest(head: String, state: PullRequest.State = .open, target: String = "") -> PullRequest {
        PullRequest(
            number: 7, hostID: "PR_7", title: "T", body: "", author: .init(login: "alice"), state: state,
            source: .init(name: "feature", sha: head, repository: "contoso/app"), target: .init(name: "main", sha: target, repository: "contoso/app"),
            created: .now, updated: .now, closed: nil, labels: [], assignees: [], requestedReviewers: [], requestedTeams: [],
            reviewDecision: nil, mergeState: .unknown, webURL: URL(string: "https://github.com/contoso/app/pull/7")!
        )
    }
    func load(_ pullRequest: PullRequest, fetch: PullRequestChanges.Fetch = PullRequestChanges.fetch) async throws -> PullRequestChanges {
        try await PullRequestChanges.load(pullRequest, refspec: "refs/pull/7/head", remote: "origin", allowsPrompts: false, in: clone, fetch: fetch)
    }
    func files(_ range: PullRequestRange, _ changes: PullRequestChanges) async throws -> PullRequestFiles {
        try await PullRequestFiles.load(range, of: changes, remote: "origin", allowsPrompts: false, in: clone)
    }
}

@Suite("Changes of a pull request")
struct PullRequestChangesTests {
    @Test func comparesWithTheCommitWhereItLeftTheTarget() async throws {
        let server = try await Server(), head = try await server.sha("feature"), base = try await server.sha("main~1")
        defer { try? FileManager.default.removeItem(at: server.root) }
        let refs = try await server.git("for-each-ref", "refs/heads", "refs/remotes", in: server.clone)
        let changes = try await server.load(server.pullRequest(head: head))
        #expect(changes.base == base && changes.head == head && !changes.isOutdated)
        #expect(changes.commits.map(\.subject) == ["second", "first"])
        // No branch moved, not even origin/main.
        #expect(try await server.git("for-each-ref", "refs/heads", "refs/remotes", in: server.clone) == refs)
        #expect(!FileManager.default.fileExists(atPath: server.clone.appendingPathComponent(".git/FETCH_HEAD").path))
        #expect(try await server.git("for-each-ref", "--format=%(refname)", "refs/cairn", in: server.clone) == "refs/cairn/pr/7/base\nrefs/cairn/pr/7/head")

        let all = try await server.files(.all, changes)
        #expect(all.files == [
            FileChange(status: "M", path: "a.txt"), FileChange(status: "R", path: "new.txt", originalPath: "old.txt"), FileChange(status: "A", path: "x.lock"),
        ])
        #expect(all.stat == DiffStat(added: 2, deleted: 0) && all.generated == ["x.lock"])
        let blobs = ["a.txt": try await server.sha("feature:a.txt"), "new.txt": try await server.sha("feature:new.txt"), "x.lock": try await server.sha("feature:x.lock")]
        #expect(all.blobs == blobs)

        #expect(try await server.files(.commit(head), changes).files.map(\.path) == ["new.txt"])
        #expect(try await server.files(.sinceReview(server.sha("feature~1")), changes).files.map(\.path) == ["new.txt"])
        #expect(await changes.signatures(in: server.clone) == [head: .unsigned, try await server.sha("feature~1"): .unsigned])
    }

    @Test func aMergedOneStillHasItsChanges() async throws {
        let server = try await Server(), head = try await server.sha("feature"), before = try await server.sha("main")
        defer { try? FileManager.default.removeItem(at: server.root) }
        try await server.git("merge", "-q", "--no-ff", "-m", "merge", "feature")
        let changes = try await server.load(server.pullRequest(head: head, state: .merged, target: before))
        #expect(changes.commits.count == 2)
        #expect(try await server.files(.all, changes).files.count == 3)
    }

    @Test func theFirstCommitOfARepositoryComparesWithNothing() {
        let commit = Commit(sha: String(repeating: "a", count: 40), parents: [], refs: [], author: "", email: "", date: .now, subject: "")
        let changes = PullRequestChanges(base: "b", head: "h", commits: [commit], isOutdated: false)
        #expect(changes.ends(of: .commit(commit.sha)) == (TextDiffCommand.emptyTreeSHA1, commit.sha))
        #expect(changes.ends(of: .all) == ("b", "h") && changes.ends(of: .sinceReview("r")) == ("r", "h"))
    }

    @Test func fetchesAgainWhenTheHostNamesAnotherCommit() async throws {
        let server = try await Server(), head = try await server.sha("feature"), count = Counter()
        defer { try? FileManager.default.removeItem(at: server.root) }
        let counting: PullRequestChanges.Fetch = { await count.add(); try await PullRequestChanges.fetch($0, $1, $2, $3) }
        #expect(try await !server.load(server.pullRequest(head: head), fetch: counting).isOutdated)
        #expect(await count.value == 1)
        let late = try await server.load(server.pullRequest(head: String(repeating: "f", count: 40)), fetch: counting)
        #expect(late.isOutdated && late.head == head)
        #expect(await count.value == 3)
    }

    @Test func aReviewBeforeAForcePushIsFetchedToo() async throws {
        let server = try await Server(), reviewed = try await server.sha("feature")
        defer { try? FileManager.default.removeItem(at: server.root) }
        try await server.git("config", "uploadpack.allowAnySHA1InWant", "true")
        try await server.git("switch", "-q", "feature")
        try await server.git("reset", "-q", "--hard", "HEAD~1")
        try await server.git("update-ref", "refs/pull/7/head", "feature")
        let changes = try await server.load(server.pullRequest(head: server.sha("feature")))
        #expect(try await server.files(.sinceReview(reviewed), changes).files == [FileChange(status: "R", path: "old.txt", originalPath: "new.txt")])
    }

    @Test func saysWhenNothingIsShared() async throws {
        let server = try await Server()
        defer { try? FileManager.default.removeItem(at: server.root) }
        try await server.git("switch", "-q", "--orphan", "other")
        try await server.git("commit", "-q", "--allow-empty", "-m", "other")
        try await server.git("update-ref", "refs/pull/7/head", "other")
        await #expect(throws: PullRequestError.self) { try await server.load(server.pullRequest(head: server.sha("other"))) }
    }

    @Test func findsTheRemoteOfTheRepository() throws {
        let remotes = [Remote(name: "origin", url: "git@github.com:alice/app.git"), Remote(name: "upstream", url: "https://github.com/Contoso/App")]
        let context = try #require(GitHostingService.hostingContext(for: "https://github.com/contoso/app.git"))
        #expect(PullRequestChanges.remote(of: context, in: remotes)?.name == "upstream")
        #expect(PullRequestChanges.remote(of: context, in: [remotes[0]]) == nil)
    }

    @Test func aViewedFileThatChangesLosesItsMark() throws {
        let files = PullRequestFiles(start: "a", end: "b", files: [], stat: DiffStat(added: 0, deleted: 0), blobs: ["a": "1", "b": "2"], generated: [])
        let context = try #require(GitHostingService.hostingContext(for: "https://github.com/contoso/app"))
        var state = RepoUIState(), key = RepoUIState.viewedKey(7, on: context)
        state.setViewed("a", "1", of: key)
        state.setViewed("b", "old", of: key)
        state = try JSONDecoder().decode(RepoUIState.self, from: JSONEncoder().encode(state))
        let seen = state.viewedFiles(of: key)
        #expect(files.viewed("a", in: seen) == .yes && files.viewed("b", in: seen) == .changedSince && files.viewed("c", in: seen) == .no)
        state.setViewed("a", nil, of: key)
        #expect(state.viewedFiles(of: key) == ["b": "old"] && state.viewedFiles(of: "other").isEmpty)
        for number in 0..<60 { key = RepoUIState.viewedKey(number, on: context); state.setViewed("a", "1", of: key) }
        #expect(state.viewedFiles.count == 50 && state.viewedFiles[0].pullRequest == key)
    }

    @Test func theLatestCommitIsTheHostsUnlessGitAlreadyHasMore() {
        let commits = ["new", "old"].map { Commit(sha: $0, parents: [], refs: [], author: "", email: "", date: .now, subject: "") }
        let fetched = PullRequestChanges(base: "b", head: "new", commits: commits, isOutdated: true)
        #expect(PullRequestChanges.latest(host: "old", fetched: fetched) == "new")
        #expect(PullRequestChanges.latest(host: "newer", fetched: fetched) == "newer" && PullRequestChanges.latest(host: "a", fetched: nil) == "a")
    }

    @Test func readsTheContentOfEachFile() {
        let output = ":100644 100644 a1 b1 M\0a b.txt\0:100644 000000 a2 00 D\0gone\0:100644 100644 a3 b3 R090\0old\0new\0"
        #expect(PullRequestFiles.parseBlobs(output) == ["a b.txt": "b1", "gone": "00", "new": "b3"])
    }
}

private actor Counter {
    var value = 0
    func add() { value += 1 }
}
