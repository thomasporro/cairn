import Foundation
@testable import GitCore
import Testing

@Suite("New pull request")
struct PullRequestDraftTests {
    private static let origin = Remote(name: "origin", url: "git@github.com:alice/app.git")
    private static let upstream = Remote(name: "upstream", url: "https://github.com/contoso/app.git")

    private static func local(_ name: String, _ upstream: String = "") -> Branch {
        Branch(ref: "refs/heads/\(name)", name: name, isRemote: false, upstream: upstream.isEmpty ? "" : "refs/remotes/\(upstream)")
    }
    private static func remote(_ name: String) -> Branch { Branch(ref: "refs/remotes/\(name)", name: name, isRemote: true) }
    private static func commit(_ subject: String) -> Commit {
        Commit(sha: subject, parents: ["p"], refs: [], author: "A", email: "a@example.com", date: .now, subject: subject)
    }

    /// `origin/main` with `extra` files, and `feature/login-crash` with one commit, not pushed.
    private func withRepo(_ extra: [String: String] = [:], _ work: (URL, _ git: (String...) async throws -> Void) async throws -> Void) async throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("pr-draft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: String...) async throws { _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com"] + args, in: repo) }
        try await git("init", "-q", "-b", "main")
        for (path, text) in extra.merging(["a.txt": "a\n"], uniquingKeysWith: { $1 }) {
            let file = repo.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try await git("add", "-A")
        try await git("commit", "-q", "-m", "base")
        try await git("update-ref", "refs/remotes/origin/main", "HEAD")
        try await git("switch", "-q", "-c", "feature/login-crash")
        try Data("a\nb\n".utf8).write(to: repo.appendingPathComponent("a.txt"))
        try await git("commit", "-q", "-am", "Fix the crash", "-m", "It was nil.")
        try await work(repo, git)
    }

    @Test func aRouteKnowsTheForkAndTheBranchOnTheRemote() throws {
        let fork = try #require(PullRequestRoute(from: Self.local("fix", "origin/fix"), remotes: [Self.origin, Self.upstream]))
        #expect(fork.remote == "origin" && fork.base == "upstream" && fork.isFork && fork.context.organization == "contoso" && !fork.setsUpstream)
        let own = try #require(PullRequestRoute(from: Self.local("login", "origin/feature/login"), remotes: [Self.origin]))
        #expect(own.branch == "feature/login" && !own.isFork)
        let remote = try #require(PullRequestRoute(from: Self.remote("origin/feature/x"), remotes: [Self.origin]))
        #expect(remote.branch == "feature/x" && remote.local == nil)
        // Not Cairn's to create: another host, or the copy of someone's pull request.
        #expect(PullRequestRoute(from: Self.local("fix"), remotes: [Remote(name: "origin", url: "https://gitlab.com/contoso/app.git")]) == nil)
        #expect(PullRequestRoute(from: Self.local("pr/8-main", "carol/main"), remotes: [Self.origin, Remote(name: "carol", url: "git@github.com:carol/app.git")]) == nil)
    }

    @Test func aBranchThatTracksItsTargetIsNeverPushedThere() async throws {
        let route = try #require(PullRequestRoute(from: Self.local("fix", "origin/develop"), remotes: [Self.origin]))
        #expect(route.branch == "fix" && route.setsUpstream)
        try await withRepo { repo, _ in
            let branches = ["origin/HEAD", "origin/fix", "origin/b10", "origin/b9", "origin/main", "origin/develop", "other/x"].map(Self.remote)
            #expect(await route.targets(in: branches, repo: repo) == ["develop", "main", "b9", "b10"])
            let pushed = try #require(PullRequestRoute(from: Self.local("main", "origin/main"), remotes: [Self.origin]))
            #expect(await pushed.targets(in: branches, repo: repo).contains("main") == false)
        }
    }

    @Test func titleAndDescriptionComeFromTheCommits() {
        func text(_ commits: [String], _ message: String = "", _ template: String = "") -> PullRequestText {
            PullRequestDraft.text(branch: "feature/login-crash", commits: commits.map(Self.commit), message: message, template: template)
        }
        #expect(text(["Fix it"], "Because.\n") == PullRequestText(title: "Fix it", body: "Because."))
        #expect(text(["Two", "One"], "", "## Why\r\n\r\n") == PullRequestText(title: "Login crash", body: "## Why\n\n- One\n- Two"))
        #expect(text((0..<102).map(String.init)).body.hasSuffix("- 2\n- and 2 more"))
        #expect(["fix/APP-12-log_in", "APP-12", "main", "v2-beta", "--"].map(PullRequestDraft.readable) == ["APP-12 log in", "APP-12", "Main", "V2 beta", "--"])
    }

    @Test func templatesOfTheHostWithTheDefaultFirst() {
        let paths = ["README.md", ".github/PULL_REQUEST_TEMPLATE/b.md", ".github/PULL_REQUEST_TEMPLATE/a.md", "docs/pull_request_template.md", ".github/Pull_Request_Template.md",
                     ".gitlab/merge_request_templates/Bug.md", ".gitlab/merge_request_templates/Default.md", ".github/pull_request_template.png"]
        #expect(PullRequestDraft.templates(in: paths, of: .github)
            == [".github/Pull_Request_Template.md", ".github/PULL_REQUEST_TEMPLATE/a.md", ".github/PULL_REQUEST_TEMPLATE/b.md"])
        #expect(PullRequestDraft.templates(in: paths, of: .gitlab) == [".gitlab/merge_request_templates/Default.md", ".gitlab/merge_request_templates/Bug.md"])
        #expect(PullRequestDraft.templates(in: paths, of: .azureDevOps) == ["docs/pull_request_template.md"])
    }

    @Test func aDraftSaysWhatIsNotPushed() async throws {
        let route = try #require(PullRequestRoute(from: Self.local("feature/login-crash"), remotes: [Self.origin]))
        try await withRepo([".github/pull_request_template.md": "## Why\n"]) { repo, git in
            func load(_ template: String? = nil) async throws -> PullRequestDraft { try await PullRequestDraft.load(route, target: "main", template: template, in: repo) }
            let new = try await load()
            #expect(new.push == .newBranch && new.commits.count == 1 && new.fileCount == 1 && new.stat == DiffStat(added: 1, deleted: 0))
            #expect(new.text == PullRequestText(title: "Fix the crash", body: "## Why\n\nIt was nil.") && new.template == ".github/pull_request_template.md")
            #expect(try await load("").text.body == "It was nil.")

            let pushed = "refs/remotes/origin/feature/login-crash"
            try await git("update-ref", pushed, "HEAD")
            #expect(try await load().push == .none)
            try await git("commit", "-q", "--allow-empty", "-m", "More")
            #expect(try await load().push == .ahead(1))
            #expect(PullRequestDraft.Push.ahead(1).text(route) == "This branch has 1 commit that is not on origin.")
            // Someone else pushed, and this branch is only older: the pull request has what is on the host.
            try await git("update-ref", pushed, "HEAD")
            try await git("reset", "-q", "--hard", "HEAD~1")
            let older = try await load()
            #expect(older.push == .none && older.commits.count == 2)
            try await git("commit", "-q", "--allow-empty", "-m", "Mine")
            #expect(try await load().push == .diverged(ahead: 1, behind: 1))

            // Merges are not the change.
            try await git("switch", "-q", "main")
            try await git("commit", "-q", "--allow-empty", "-m", "On main")
            try await git("update-ref", "refs/remotes/origin/main", "HEAD")
            try await git("switch", "-q", "-C", "feature/login-crash", "\(pushed)~1")
            try await git("merge", "-q", "--no-ff", "-m", "Merge main", "main")
            let merged = try await load()
            #expect(merged.commits.count == 2 && merged.text.title == "Fix the crash" && merged.fileCount == 1)

            try await git("update-ref", "refs/remotes/origin/main", "HEAD")
            #expect(try await load().commits.isEmpty)
            try await git("switch", "-q", "--orphan", "alone")
            try await git("commit", "-q", "--allow-empty", "-m", "Alone")
            let alone = try #require(PullRequestRoute(from: Self.local("alone"), remotes: [Self.origin]))
            await #expect(throws: PullRequestError.self) { try await PullRequestDraft.load(alone, target: "main", in: repo) }
        }
    }

    @Test func theUsersTextIsKeptPerBranch() throws {
        var state = RepoUIState()
        let routes = try (0..<22).map { try #require(PullRequestRoute(from: Self.local("b\($0)"), remotes: [Self.origin])) }
        for route in routes { state.setPullRequestDraft(PullRequestText(title: route.branch, body: "B"), target: "main", of: route) }
        let loaded = try JSONDecoder().decode(RepoUIState.self, from: JSONEncoder().encode(state))
        #expect(loaded.pullRequestDraft(of: routes[21])?.text == PullRequestText(title: "b21", body: "B") && loaded.pullRequestDraft(of: routes[21])?.target == "main")
        #expect(loaded.pullRequestDraft(of: routes[1]) == nil && loaded.pullRequestDraft(of: routes[2]) != nil)
        state.setPullRequestDraft(nil, target: "main", of: routes[21])
        #expect(state.pullRequestDraft(of: routes[21]) == nil)
    }
}
