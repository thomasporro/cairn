import Foundation
import Testing
@testable import GitCore

/// The repository, a fork of it and a clone. Real addresses are not reached: `fetch` uses the folders instead.
private struct Forge {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pr-checkout-\(UUID().uuidString)")
    var server: URL { root.appendingPathComponent("server") }
    var fork: URL { root.appendingPathComponent("fork") }
    var clone: URL { root.appendingPathComponent("clone") }
    static let origin = Remote(name: "origin", url: "git@github.com:contoso/app.git")

    init() async throws {
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        try await git("init", "-q", "-b", "main")
        try await commit("base", "a.txt")
        for copy in [fork, clone] { _ = try await Git.run(["clone", "-q", server.path, copy.path], in: root) }
        try await git("config", "user.name", "T", in: clone)
        try await git("config", "user.email", "t@example.com", in: clone)
        try await git("remote", "set-url", "origin", Self.origin.url, in: clone)
        try await git("switch", "-q", "-c", "feature/login")
        try await commit("one", "b.txt")
        try await git("switch", "-q", "main")
        try await commit("fork", "c.txt", in: fork)
        try await git("fetch", "-q", fork.path, "main:refs/pull/8/head")
    }

    @discardableResult func git(_ args: String..., in repo: URL? = nil) async throws -> String {
        try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com"] + args, in: repo ?? server).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    @discardableResult func commit(_ message: String, _ file: String, in repo: URL? = nil) async throws -> String {
        try Data("\(message)\n".utf8).write(to: (repo ?? server).appendingPathComponent(file))
        try await git("add", "-A", in: repo)
        try await git("commit", "-q", "-m", message, in: repo)
        return try await git("rev-parse", "HEAD", in: repo)
    }

    var fetch: PullRequestChanges.Fetch {
        { [server, fork] remote, refspecs, _, repo in
            _ = try await Git.run(PullRequestChanges.fetchArgs(remote: (remote == "origin" ? server : fork).path, refspecs: refspecs), in: repo)
        }
    }

    func item(isFork: Bool = false, allowsEdits: Bool = false, state: PullRequest.State = .open) -> PullRequest {
        var item = PullRequest(
            number: isFork ? 8 : 7, hostID: "PR", title: "T", body: "", author: .init(login: "carol"), state: state,
            source: .init(name: isFork ? "main" : "feature/login", sha: "", repository: isFork ? "carol/app" : "contoso/app"),
            target: .init(name: "main", sha: "", repository: "contoso/app"),
            created: .now, updated: .now, closed: nil, labels: [], assignees: [], requestedReviewers: [], requestedTeams: [],
            reviewDecision: nil, mergeState: .unknown, webURL: URL(string: "https://github.com/contoso/app/pull/7")!
        )
        item.allowsEdits = allowsEdits
        return item
    }
    func prepare(_ item: PullRequest, remotes: [Remote] = [origin]) async throws -> PullRequestCheckout {
        let refs = try await git("for-each-ref", "--format=%(refname) %(upstream)", "refs/heads", in: clone)
        let branches = refs.split(separator: "\n").map { line in
            let parts = line.split(separator: " ").map(String.init), name = String(parts[0].dropFirst("refs/heads/".count))
            return Branch(ref: parts[0], name: name, isRemote: false, upstream: parts.count > 1 ? parts[1] : "")
        }
        return try await PullRequestCheckout.prepare(
            item, access: nil, refspec: "refs/pull/\(item.number)/head", base: Self.origin, remotes: remotes, branches: branches, in: clone, fetch: fetch
        )
    }
    /// Branch, upstream and commit of a folder.
    func state(_ folder: URL? = nil) async throws -> String {
        let name = try await git("branch", "--show-current", in: folder ?? clone)
        return try await git("for-each-ref", "--format=%(refname:short) %(upstream:short) %(contents:subject)", "refs/heads/\(name)", in: folder ?? clone)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Check out a pull request")
struct PullRequestCheckoutTests {
    @Test func aBranchOfTheRepositoryIsTracked() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        let plan = try await forge.prepare(forge.item())
        #expect(plan.place == .remote("origin") && plan.localName == "feature/login" && plan.existing == nil && !plan.needsSheet)
        try await plan.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login one")

        // The author pushed: the branch moves on, also while it is checked out.
        try await forge.git("switch", "-q", "feature/login")
        try await forge.commit("two", "b.txt")
        let next = try await forge.prepare(forge.item())
        #expect(next.existing?.behind == 1 && !next.needsSheet)
        try await next.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login two")

        // My own commits on top stay.
        try await forge.commit("mine", "d.txt", in: forge.clone)
        try await forge.git("switch", "-q", "main", in: forge.clone)
        let ahead = try await forge.prepare(forge.item())
        #expect(ahead.existing?.ahead == 1 && !ahead.needsSheet)
        try await ahead.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login mine")
    }

    @Test func aBranchWithOtherCommitsIsOverwrittenOnlyWhenAsked() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        try await forge.git("switch", "-q", "-c", "feature/login", in: forge.clone)
        try await forge.commit("mine", "d.txt", in: forge.clone)
        try await forge.git("switch", "-q", "main", in: forge.clone)
        let plan = try await forge.prepare(forge.item())
        #expect(plan.isDiverged && plan.needsSheet)
        try await plan.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login mine")
        try await plan.run(overwrites: true, in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login one")
    }

    @Test func aForkIsAddedAsARemoteWhenItsAuthorAllowsEdits() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        let plan = try await forge.prepare(forge.item(isFork: true, allowsEdits: true))
        #expect(plan.place == .newRemote("carol", url: "git@github.com:carol/app.git") && plan.needsSheet)
        #expect(try await forge.git("remote", in: forge.clone) == "origin")
        // A fork that cannot be fetched leaves no remote behind.
        await #expect(throws: GitError.self) { try await plan.run(in: forge.clone) { _, _, _, _ in throw GitError(message: "no") } }
        #expect(try await forge.git("remote", in: forge.clone) == "origin")

        // Local files are in the way, and the second try goes on from there.
        let blocker = forge.clone.appendingPathComponent("c.txt")
        try Data("mine".utf8).write(to: blocker)
        await #expect(throws: GitError.self) { try await plan.run(in: forge.clone, fetch: forge.fetch) }
        try FileManager.default.removeItem(at: blocker)
        try await plan.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "pr/8-main carol/main fork")
        // The branch of the fork goes away: fetching still works.
        try await forge.git("branch", "-m", "main", "other", in: forge.fork)
        try await forge.git("remote", "set-url", "carol", forge.fork.path, in: forge.clone)
        try await forge.git("fetch", "-q", "carol", in: forge.clone)
        #expect(try await forge.git("branch", "-r", "--list", "carol/*", in: forge.clone) == "carol/main")
    }

    @Test func aForkWithoutEditsIsACopy() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        let item = forge.item(isFork: true), plan = try await forge.prepare(item)
        #expect(plan.place == .copy(.authorDisallows) && plan.needsSheet)
        try await plan.run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "pr/8-main  fork")
        #expect(try await forge.git("remote", in: forge.clone) == "origin")
        let copy = Branch(ref: "refs/heads/pr/8-main", name: "pr/8-main", isRemote: false)
        #expect(item.isCopy(copy) && !forge.item().isCopy(copy))
        #expect(!item.isCopy(Branch(ref: copy.ref, name: copy.name, isRemote: false, upstream: "refs/remotes/origin/x")))
        let again = try await forge.prepare(item)
        #expect(!again.needsSheet)
    }

    @Test func aWorktreeLeavesThisFolderAlone() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        let folder = forge.root.appendingPathComponent("tree"), second = forge.root.appendingPathComponent("tree 2")
        try await forge.prepare(forge.item()).run(worktree: folder.path, in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state(folder) == "feature/login origin/feature/login one")
        #expect(try await forge.state() == "main origin/main base")
        // A branch that is there moves first.
        try await forge.git("branch", "pr/8-main", "main", in: forge.clone)
        try await forge.prepare(forge.item(isFork: true)).run(worktree: second.path, in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state(second) == "pr/8-main  fork")
    }

    @Test func aCloneOfOneBranchLearnsTheOther() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        try await forge.git("config", "remote.origin.fetch", "+refs/heads/main:refs/remotes/origin/main", in: forge.clone)
        try await forge.prepare(forge.item()).run(in: forge.clone, fetch: forge.fetch)
        #expect(try await forge.state() == "feature/login origin/feature/login one")
        #expect(PullRequestCheckout.fetches("+refs/heads/*:refs/remotes/origin/*", "a/b") && PullRequestCheckout.fetches("refs/heads/a*:x*", "a"))
        #expect(!PullRequestCheckout.fetches("+refs/heads/main:x", "mainline") && !PullRequestCheckout.fetches("+refs/heads/b*:x*", "a"))
    }

    @Test func conflictsWithTheTargetAreThereToResolve() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        try await forge.commit("on main", "b.txt")
        try await forge.prepare(forge.item()).run(in: forge.clone, fetch: forge.fetch)
        await #expect(throws: GitError.self) { try await PullRequestCheckout.mergeTarget("main", from: "origin", in: forge.clone, fetch: forge.fetch) }
        #expect(MergeCommand.isMergeInProgress(in: forge.clone))
        #expect(try await forge.git("diff", "--name-only", "--diff-filter=U", in: forge.clone) == "b.txt")
    }

    @Test func whereItIsPushedTo() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        func place(_ item: PullRequest, _ login: String? = nil, canMerge: Bool = true, base: Remote = Forge.origin, others: [Remote] = []) -> PullRequestCheckout.Place {
            let access = login.map { PullRequestAccess(login: $0, canEdit: true, canClose: true, canReopen: true, canMerge: canMerge) }
            return PullRequestCheckout.place(of: item, access: access, base: base, remotes: [base] + others)
        }
        let fork = forge.item(isFork: true), open = forge.item(isFork: true, allowsEdits: true)
        let mine = PullRequestCheckout.Place.newRemote("carol", url: "git@github.com:carol/app.git")
        #expect(place(fork, "Carol", canMerge: false) == mine && place(open, "bob") == mine)
        #expect(place(open, "bob", canMerge: false) == .copy(.noAccess) && place(fork, "bob") == .copy(.authorDisallows))
        #expect(place(forge.item(state: .merged)) == .copy(.closed))
        // Remotes that are there, under any name.
        #expect(place(fork, others: [Remote(name: "x", url: "https://github.com/Carol/App.git")]) == .remote("x"))
        #expect(place(open, others: [Remote(name: "Carol", url: "https://github.com/carol/web")]) == .newRemote("carol-app", url: "git@github.com:carol/app.git"))
        // A token in the address stays where it is.
        let https = Remote(name: "origin", url: "https://bob:secret@github.com/contoso/app.git")
        #expect(place(open, base: https) == .newRemote("carol", url: "https://github.com/carol/app.git"))
        #expect(place(open, base: Remote(name: "origin", url: "ssh://git@github.com/contoso/app")) == .newRemote("carol", url: "ssh://git@github.com/carol/app"))
    }

    @Test func aBranchOfAForkKeepsTheRepositoryOnScreen() {
        let remotes = [Forge.origin, Remote(name: "carol", url: "git@github.com:carol/app.git")]
        func owner(_ name: String) -> String? {
            PullRequests.context(for: Branch(ref: "refs/heads/\(name)", name: name, isRemote: false, upstream: "refs/remotes/carol/fix/login"), remotes: remotes)?.organization
        }
        #expect(owner("pr/8-fix/login") == "contoso" && owner("fix/login") == "carol" && owner("pr/x-fix/login") == "carol" && owner("pr/-fix/login") == "carol")
    }

    @Test func aBranchNameThatIsNoneIsRefused() async throws {
        let forge = try await Forge()
        defer { forge.remove() }
        let item = forge.item(), base = Forge.origin
        let bad = PullRequest(
            number: 7, hostID: "PR", title: "T", body: "", author: item.author, state: .open, source: .init(name: "a:refs/heads/main", sha: "", repository: "contoso/app"),
            target: item.target, created: .now, updated: .now, closed: nil, labels: [], assignees: [], requestedReviewers: [], requestedTeams: [],
            reviewDecision: nil, mergeState: .unknown, webURL: item.webURL
        )
        await #expect(throws: PullRequestError.self) {
            try await PullRequestCheckout.prepare(bad, access: nil, refspec: "x", base: base, remotes: [base], branches: [], in: forge.clone, fetch: forge.fetch)
        }
    }
}
