import Foundation
@testable import GitCore
import Testing

@Suite("Pull request page")
struct PullRequestPageTests {
    /// A repository with `refs` on its only commit. The remote is a folder next to it.
    private func makeRepo(_ refs: [String] = [], head: String? = nil) async throws -> URL {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-pr-\(UUID().uuidString)/repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
        _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "A"], in: repo)
        for ref in refs { _ = try await Git.run(["update-ref", "refs/remotes/\(ref)", "HEAD"], in: repo) }
        if let head { _ = try await Git.run(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/\(head)"], in: repo) }
        return repo
    }

    @Test func targetIsTheDefaultBranchElseMainElseMaster() async throws {
        func target(_ refs: [String], head: String? = nil) async throws -> String? {
            try await PullRequestPage.defaultBranch(of: "origin", in: makeRepo(refs, head: head))
        }
        #expect(try await target(["origin/main", "origin/team/develop"], head: "team/develop") == "team/develop")
        #expect(try await target(["origin/main", "origin/master"]) == "main")
        #expect(try await target(["origin/master"]) == "master")
        #expect(try await target(["origin/trunk"]) == nil)
        // The default branch was deleted on the server.
        #expect(try await target(["origin/master"], head: "gone") == "master")
    }

    @Test func pageUsesTheTargetOfTheParentAndNeverTheBranchItself() async throws {
        let origin = Remote(name: "origin", url: "https://gitlab.com/me/app"), upstream = Remote(name: "upstream", url: "https://gitlab.com/contoso/app")
        let repo = try await makeRepo(["origin/main", "upstream/master"], head: "main")
        func target(_ branch: String, _ remotes: [Remote]) async -> String? {
            let url = await PullRequestPage.url(for: branch, on: origin, remotes: remotes, in: repo)
            return url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?.first { $0.name.contains("target") }?.value
        }
        #expect(await target("fix", [origin]) == "main")
        #expect(await target("main", [origin]) == nil)
        #expect(await target("fix", [origin, upstream]) == "master")
        #expect(await PullRequestPage.urlAfterPush(of: "main", to: origin, remotes: [origin], in: repo) == nil)
        #expect(await PullRequestPage.urlAfterPush(of: "fix", to: origin, remotes: [origin], in: repo) != nil)
        // The first push to an empty repository.
        let empty = try await makeRepo(["origin/trunk"])
        #expect(await PullRequestPage.urlAfterPush(of: "trunk", to: origin, remotes: [origin], in: empty) == nil)
        #expect(await PullRequestPage.url(for: "fix", on: Remote(name: "origin", url: "/local"), remotes: [], in: repo) == nil)
    }

    @Test func aPushAddressOfItsOwnIsTheSource() async throws {
        let repo = try await makeRepo(["origin/main"])
        func page(_ fetch: String, _ push: String) async -> String? {
            let remote = Remote(name: "origin", url: fetch, pushURL: push)
            return await PullRequestPage.url(for: "fix", on: remote, remotes: [remote], in: repo)?.absoluteString
        }
        #expect(await page("https://github.com/contoso/app", "git@github.com:me/app.git") == "https://github.com/me/app/compare/fix?expand=1")
        #expect(await page("https://codeberg.org/contoso/app", "git@codeberg.org:me/app.git") == "https://codeberg.org/contoso/app/compare/main...me/app:fix?expand=1")
        #expect(await page("https://codeberg.org/contoso/app", "git@codeberg.org:contoso/app.git") == "https://codeberg.org/contoso/app/compare/main...fix?expand=1")
        #expect(await page("https://codeberg.org/contoso/app", "/a/folder") == "https://codeberg.org/contoso/app/compare/main...fix?expand=1")
    }

    @Test func pushTellsWhetherTheBranchIsNew() async throws {
        let repo = try await makeRepo()
        let server = repo.deletingLastPathComponent().appendingPathComponent("server.git")
        _ = try await Git.run(["init", "--bare", server.path], in: repo)
        // A server that prints git's own words must not count.
        let hook = server.appendingPathComponent("hooks/post-receive")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho '* [new branch] x -> x'\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        _ = try await Git.run(["remote", "add", "origin", server.path], in: repo)
        _ = try await Git.run(["tag", "v1"], in: repo)
        func push(tags: Bool = false) async throws -> Bool {
            try await PushCommand.push(localBranch: "main", remote: "origin", remoteBranch: "topic", withTags: tags, in: repo)
        }
        #expect(try await push())
        #expect(try await !push(tags: true))
        _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "B"], in: repo)
        #expect(try await !push())
    }
}
