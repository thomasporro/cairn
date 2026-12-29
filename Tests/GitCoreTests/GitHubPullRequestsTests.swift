import Foundation
@testable import GitCore
import os
import Testing

private final class Tokens: HostingTokenStorage {
    private let items = OSAllocatedUnfairLock(initialState: [String: Data]())
    func read(_ key: String, interactive: Bool) throws -> Data? { items.withLock { $0[key] } }
    func write(_ data: Data, for key: String) throws { items.withLock { $0[key] = data } }
    func delete(_ key: String) throws { items.withLock { $0[key] = nil } }
}

/// A host that answers from a list, and keeps what it was asked.
private final class Host: Sendable {
    struct Answer: Sendable {
        var status = 200, body = "{}", headers: [String: String] = [:]
    }
    /// By method and path with query, or the start of a GraphQL text.
    let answers: OSAllocatedUnfairLock<[String: Answer]>
    let requests = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
    init(_ answers: [String: Answer]) { self.answers = OSAllocatedUnfairLock(initialState: answers) }

    var send: AccountConnectionTest.Send {
        { request in
            self.requests.withLock { $0.append(request) }
            let url = request.url!, text = Self.json(request)["query"] as? String
            let key = "\(request.httpMethod!) \(url.path())\(url.query(percentEncoded: true).map { "?\($0)" } ?? "")"
            let answer = self.answers.withLock { all in
                text.map { text in all.first { text.hasPrefix($0.key) }?.value } ?? all[key]
            } ?? Answer(status: 404)
            return (Data(answer.body.utf8), HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
        }
    }
    static func json(_ request: URLRequest) -> [String: Any] {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
    var log: [String] { requests.withLock { $0.map { "\($0.httpMethod!) \($0.url!.path())" } } }
    var bodies: [[String: Any]] { requests.withLock { $0 }.map(Self.json) }
}

/// The answers have the shape of the real ones, with invented names.
@Suite("GitHub pull requests")
struct GitHubPullRequestsTests {
    private static func pull(_ number: Int, author: String = "alice", head: String = "contoso/app") -> String {
        """
        {"number": \(number), "node_id": "PR_\(number)", "title": "Fix login", "body": null, "state": "open", "draft": false, "merged_at": null,
        "user": {"login": "\(author)", "avatar_url": "https://example.com/a.png"}, "html_url": "https://github.com/contoso/app/pull/\(number)",
        "head": {"ref": "feature/login", "sha": "aaa", "repo": {"full_name": "\(head)"}}, "base": {"ref": "main", "sha": "bbb", "repo": {"full_name": "contoso/app"}},
        "created_at": "2026-01-02T03:04:05Z", "updated_at": "2026-02-02T03:04:05Z", "labels": [{"name": "bug", "color": "d73a4a"}],
        "assignees": [{"login": "bob"}], "requested_reviewers": [{"login": "carol"}], "requested_teams": [{"name": "Core"}]}
        """
    }
    private static let decisions = "query($ids"

    /// Each test has an account of its own, because refusals and the cache are shared.
    private func gitHub(
        _ host: Host, account: HostingAccount? = HostingAccount(provider: .github), source: String = "https://github.com/contoso/app",
        base: String = "https://github.com/contoso/app"
    ) throws -> GitHubPullRequests {
        let context = try #require(GitHostingService.hostingContext(for: base)), head = try #require(GitHostingService.hostingContext(for: source))
        return GitHubPullRequests(
            context: context, source: head, repository: "contoso/app",
            client: PullRequestClient(host: context.webServer, account: account, token: "secret", send: host.send)
        )
    }

    private func error(_ work: () async throws -> some Any) async -> (any Error)? {
        do { _ = try await work(); return nil } catch { return error }
    }

    // MARK: Reading

    @Test func readsAPullRequestFromAFork() async throws {
        let host = Host([
            "GET /repos/contoso/app/pulls/7": .init(body: Self.replacing(#""mergeable_state": "dirty", "body": "Text""#, head: "alice/app")),
            Self.decisions: .init(body: #"{"data": {"nodes": [{"id": "PR_7", "reviewDecision": "CHANGES_REQUESTED", "mergeStateStatus": "BEHIND"}, null]}}"#),
        ])
        let item = try await gitHub(host).get(7)
        #expect(item.number == 7 && item.title == "Fix login" && item.body == "Text" && item.author.login == "alice" && item.state == .open)
        #expect(item.author.avatarURL?.absoluteString == "https://example.com/a.png")
        #expect(item.source == .init(name: "feature/login", sha: "aaa", repository: "alice/app") && item.isFromFork)
        #expect(item.target == .init(name: "main", sha: "bbb", repository: "contoso/app"))
        #expect(item.labels == [.init(name: "bug", color: "d73a4a")] && item.assignees.map(\.login) == ["bob"])
        #expect(item.requestedReviewers.map(\.login) == ["carol"] && item.requestedTeams == ["Core"])
        #expect(item.reviewDecision == .changesRequested && item.mergeState == .behind)
        #expect(item.updated.timeIntervalSince(item.created) == 31 * 86400)
        #expect(host.requests.withLock { $0 }.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret" })
    }

    @Test(arguments: [
        (#""draft": true"#, PullRequest.State.draft), (#""state": "closed""#, .closed),
        (#""state": "closed", "merged_at": "2026-02-02T03:04:05Z""#, .merged), (#""user": null, "head": {"ref": "x", "sha": "a", "repo": null}"#, .open),
    ])
    func readsTheStateAlsoOfADeletedAuthorAndFork(changes: String, state: PullRequest.State) async throws {
        let item = try await gitHub(Host(["GET /repos/contoso/app/pulls/7": .init(body: Self.replacing(changes))])).get(7)
        #expect(item.state == state && item.reviewDecision == nil)
        if changes.contains("user") { #expect(item.author.login == "ghost" && item.source.repository == nil && item.isFromFork) }
    }

    /// Number 7 with other values.
    private static func replacing(_ changes: String, head: String = "contoso/app") -> String {
        var all = try! JSONSerialization.jsonObject(with: Data(pull(7, head: head).utf8)) as! [String: Any]
        all.merge(try! JSONSerialization.jsonObject(with: Data("{\(changes)}".utf8)) as! [String: Any]) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: all), as: UTF8.self)
    }

    @Test func listsEveryPageAndFiltersForMe() async throws {
        let path = "GET /repos/contoso/app/pulls?direction=desc&page="
        let host = Host([
            path + "1&per_page=100&sort=updated&state=open": .init(
                body: "[\(Self.pull(1)), \(Self.pull(2, author: "carol"))]", headers: ["Link": "<https://evil.example/x>; rel=\"next\""]
            ),
            path + "2&per_page=100&sort=updated&state=open": .init(body: "[\(Self.pull(3))]", headers: ["Link": "<https://api.github.com/x>; rel=\"prev\""]),
            "GET /user": .init(body: #"{"login": "carol"}"#),
        ])
        let gitHub = try gitHub(host)
        #expect(try await gitHub.list(state: .open, filter: .all).map(\.number) == [1, 2, 3])
        #expect(try await gitHub.list(state: .open, filter: .mine).map(\.number) == [2])
        #expect(try await gitHub.list(state: .open, filter: .reviewRequested).map(\.number) == [1, 2, 3])
        #expect(try await gitHub.list(state: .open, filter: .assigned).isEmpty)
        #expect(host.requests.withLock { $0 }.allSatisfy { $0.url?.host() == "api.github.com" })
    }

    @Test func aListStopsAt500() async throws {
        let page = "[\(Array(repeating: Self.pull(1), count: 100).joined(separator: ","))]"
        let host = Host(Dictionary(uniqueKeysWithValues: (1...9).map {
            ("GET /repos/contoso/app/pulls?direction=desc&page=\($0)&per_page=100&sort=updated&state=all", .init(body: page, headers: ["Link": "<x>; rel=\"next\""]))
        }))
        #expect(try await gitHub(host, account: nil).list(state: nil, filter: .all).count == 500)
        #expect(host.log.count == 5)
    }

    @Test func findsThePullRequestOfABranchInTheRightFork() async throws {
        let host = Host(["GET /repos/contoso/app/pulls?head=alice:feature/login&state=open": .init(
            body: "[\(Self.pull(1, head: "alice/app-2")), \(Self.pull(2, head: "Alice/app"))]"
        )])
        #expect(try await gitHub(host, source: "git@github.com:alice/app.git").forBranch("feature/login")?.number == 2)
        // Only the other fork of the same owner has one.
        #expect(try await gitHub(host, source: "git@github.com:alice/app-3.git").forBranch("feature/login") == nil)
        host.answers.withLock { $0 = ["GET /repos/contoso/app/pulls?head=contoso:a%2Bb&state=open": .init(body: "[\(Self.pull(1))]")] }
        #expect(try await gitHub(host).forBranch("a+b") == nil)
    }

    @Test func checksComeFromBothPlacesAndSayWhenSomeAreHidden() async throws {
        let runs = "GET /repos/contoso/app/commits/aaa/check-runs?page=1&per_page=100", statuses = "GET /repos/contoso/app/commits/aaa/status?page=1&per_page=100"
        let host = Host([
            runs: .init(body: """
            {"total_count": 4, "check_runs": [
             {"name": "build", "status": "completed", "conclusion": "success", "html_url": "https://example.com/1", "started_at": "2026-01-02T03:04:05Z", "completed_at": "2026-01-02T03:05:05Z"},
             {"name": "lint", "status": "completed", "conclusion": "timed_out"}, {"name": "docs", "status": "completed", "conclusion": "skipped"},
             {"name": "test", "status": "in_progress", "conclusion": null}]}
            """),
            statuses: .init(body: #"{"state": "failure", "statuses": [{"context": "ci/old", "state": "error", "target_url": null}, {"context": "ci/new", "state": "pending"}]}"#),
        ])
        let gitHub = try gitHub(host)
        let all = try await gitHub.checks("aaa")
        #expect(all.isComplete && all.checks.map(\.name) == ["build", "lint", "docs", "test", "ci/old", "ci/new"])
        #expect(all.checks.map(\.state) == [.passing, .failing, .neutral, .pending, .failing, .pending])
        #expect(all.checks[0].completed?.timeIntervalSince(all.checks[0].started!) == 60)

        host.answers.withLock { $0[runs] = .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#) }
        let part = try await gitHub.checks("aaa")
        #expect(!part.isComplete && part.checks.map(\.name) == ["ci/old", "ci/new"])
        host.answers.withLock { $0[statuses] = .init(status: 403, headers: ["x-accepted-github-permissions": "statuses=read"]) }
        #expect(await error { try await gitHub.checks("aaa") } as? PullRequestError == .missingPermission("statuses=read", message: ""))
        host.answers.withLock { $0[runs] = .init(status: 500) }
        #expect(await error { try await gitHub.checks("aaa") } as? PullRequestError == .server(status: 500))
    }

    @Test func timelineHasCommentsReviewsCommitsAndForcePushes() async throws {
        let host = Host(["GET /repos/contoso/app/issues/7/timeline?page=1&per_page=100": .init(body: """
        [{"event": "committed", "node_id": "C1", "sha": "aaa", "message": "Fix", "author": {"name": "Alice A", "date": "2025-01-01T00:00:00Z"},
          "committer": {"name": "x", "date": "2026-01-01T00:00:00Z"}, "html_url": "https://github.com/c/1"},
         {"event": "commented", "node_id": "I1", "body": "Hi", "user": {"login": "bob"}, "actor": {"login": "bob"}, "created_at": "2026-01-02T00:00:00Z"},
         {"event": "labeled", "node_id": "L1", "actor": {"login": "bob"}, "created_at": "2026-01-02T00:00:00Z"},
         {"event": "head_ref_force_pushed", "node_id": "F1", "commit_id": "ccc", "actor": {"login": "alice"}, "created_at": "2026-01-03T00:00:00Z"},
         {"event": "reviewed", "node_id": "R1", "state": "changes_requested", "body": null, "user": null, "submitted_at": "2026-01-04T00:00:00Z"},
         {"event": "reviewed", "node_id": "R2", "state": "pending", "body": "", "user": {"login": "me"}},
         {"event": "line-commented", "comments": []}]
        """)])
        let events = try await gitHub(host).timeline(7)
        #expect(events.map(\.kind) == [
            .commit(sha: "aaa", message: "Fix"), .comment(body: "Hi"), .forcePush(sha: "ccc"), .review(.changesRequested, body: ""),
        ])
        #expect(events.map(\.author.login) == ["Alice A", "bob", "alice", "ghost"])
        #expect(events == events.sorted { $0.date < $1.date })
    }

    @Test func aTimelineGoesOnAfterAPageWithNothingToShow() async throws {
        let path = "GET /repos/contoso/app/issues/7/timeline?page="
        let more = ["Link": "<x>; rel=\"next\""], label = #"[{"event": "labeled", "node_id": "L"}]"#
        var answers = Dictionary(uniqueKeysWithValues: (1...7).map { ("\(path)\($0)&per_page=100", Host.Answer(body: label, headers: more)) })
        answers["\(path)8&per_page=100"] = .init(
            body: #"[{"event": "commented", "node_id": "I", "body": "New", "user": {"login": "bob"}, "created_at": "2026-01-02T00:00:00Z"}]"#
        )
        #expect(try await gitHub(Host(answers)).timeline(7).map(\.kind) == [.comment(body: "New")])
    }

    @Test func readsThreadsWithTheirLines() async throws {
        let host = Host(["query($owner:String!,$name:String!,$number:Int!,$after": .init(body: """
        {"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage": false, "endCursor": "x"}, "nodes": [
         {"id": "T1", "isResolved": true, "isOutdated": true, "path": "a.swift", "diffSide": "LEFT", "line": null, "startLine": null, "originalLine": 12,
          "comments": {"nodes": [{"id": "M1", "body": "Why?", "createdAt": "2026-01-02T00:00:00Z", "url": "https://github.com/x", "diffHunk": "@@ -1 +1 @@", "author": null}]}}]}}}}}
        """)])
        let thread = try #require(try await gitHub(host).reviewThreads(7).first)
        #expect(thread.id == "T1" && thread.side == .left && thread.line == nil && thread.originalLine == 12 && thread.diffHunk == "@@ -1 +1 @@")
        #expect(thread.isResolved && thread.isOutdated && thread.comments.map(\.author.login) == ["ghost"])
        let variables = try #require(host.bodies[0]["variables"] as? [String: Any])
        #expect(variables["owner"] as? String == "contoso" && variables["number"] as? Int == 7 && variables["after"] == nil)
    }

    @Test func mergeOptionsHaveOnlyWhatTheRepositoryAllows() async throws {
        let host = Host(["query($owner:String!,$name:String!,$number:Int!){repository": .init(body: """
        {"data": {"repository": {"mergeCommitAllowed": false, "squashMergeAllowed": true, "rebaseMergeAllowed": true, "deleteBranchOnMerge": true,
         "viewerDefaultMergeMethod": "SQUASH", "pullRequest": {"mergeStateStatus": "BLOCKED", "viewerCanMergeAsAdmin": true}}}}
        """)])
        let options = try await gitHub(host).mergeOptions(7)
        #expect(options == .init(methods: [.squash, .rebase], preferred: .squash, deletesBranch: true, state: .blocked, canBypass: true))
    }

    @Test(arguments: [("clean", PullRequest.MergeState.clean), ("UNSTABLE", .clean), ("HAS_HOOKS", .clean), ("dirty", .conflicts), ("BLOCKED", .blocked),
                      ("draft", .blocked), ("behind", .behind), ("unknown", .unknown), ("new word", .unknown)])
    func mergeStateWords(word: String, state: PullRequest.MergeState) {
        #expect(GitHubPullRequests.mergeState(word) == state)
    }

    // MARK: Writing

    @Test func createNamesTheForkAsHead() async throws {
        let host = Host(["POST /repos/contoso/app/pulls": .init(status: 201, body: Self.pull(9))])
        let new = NewPullRequest(title: "T", body: "B", source: "feature/login", target: "main", isDraft: true)
        #expect(try await gitHub(host).create(new).number == 9)
        _ = try await gitHub(host, source: "https://github.com/alice/app").create(new)
        _ = try await gitHub(host, source: "https://github.com/contoso/app-fork").create(new)
        #expect(host.bodies.map { $0["head"] as? String } == ["feature/login", "alice:feature/login", "contoso:feature/login"])
        #expect(host.bodies.map { $0["head_repo"] as? String } == [nil, nil, "app-fork"])
        #expect(host.bodies[0]["draft"] as? Bool == true && host.bodies[0]["base"] as? String == "main")
    }

    @Test func updateSendsOnlyWhatChanged() async throws {
        let one = "/repos/contoso/app/pulls/7"
        let host = Host([
            "GET \(one)": .init(body: Self.pull(7)), "PATCH \(one)": .init(), "POST \(one)/requested_reviewers": .init(status: 201),
            "DELETE \(one)/requested_reviewers": .init(), "PUT /repos/contoso/app/issues/7/labels": .init(body: "[]"),
            "mutation($input:ConvertPullRequestToDraftInput!){convertPullRequestToDraft": .init(body: #"{"data": {}}"#),
        ])
        let gitHub = try gitHub(host, account: HostingAccount(provider: .github))
        let item = try await gitHub.get(7)
        host.requests.withLock { $0 = [] }
        _ = try await gitHub.update(item, PullRequestChange(reviewers: ["Carol"]))
        _ = try await gitHub.update(item, PullRequestChange(isDraft: false))
        #expect(host.log.allSatisfy { $0.hasPrefix("GET") || $0 == "POST /graphql" })

        host.requests.withLock { $0 = [] }
        _ = try await gitHub.update(item, PullRequestChange(title: "New", isDraft: true, reviewers: ["dave"], labels: []))
        #expect(host.log.prefix(5) == [
            "PATCH \(one)", "PUT /repos/contoso/app/issues/7/labels", "POST \(one)/requested_reviewers", "DELETE \(one)/requested_reviewers", "POST /graphql",
        ])
        #expect(host.bodies[0].keys.sorted() == ["title"] && host.bodies[1]["labels"] as? [String] == [])
        #expect(host.bodies[2]["reviewers"] as? [String] == ["dave"] && host.bodies[3]["reviewers"] as? [String] == ["carol"])
        #expect((host.bodies[4]["variables"] as? [String: [String: String]])?["input"]?["pullRequestId"] == "PR_7")
    }

    @Test func sendsReviewsCommentsStatesAndMerges() async throws {
        let one = "/repos/contoso/app/pulls/7"
        let host = Host([
            "POST \(one)/reviews": .init(), "POST /repos/contoso/app/issues/7/comments": .init(status: 201), "PATCH \(one)": .init(), "PUT \(one)/merge": .init(),
            "mutation($input:AddPullRequestReviewThreadReplyInput!){addPullRequestReviewThreadReply": .init(body: #"{"data": {}}"#),
            "mutation($input:ResolveReviewThreadInput!){resolveReviewThread": .init(body: #"{"data": {}}"#),
            "mutation($input:UnresolveReviewThreadInput!){unresolveReviewThread": .init(body: #"{"data": {}}"#),
        ])
        let gitHub = try gitHub(host)
        let thread = PullRequestThread(
            id: "T1", path: "a", side: .right, line: 1, startLine: nil, originalLine: 1, diffHunk: "", isResolved: false, isOutdated: false, comments: []
        )
        try await gitHub.submitReview(PullRequestReview(verdict: .requestChanges, body: "No", sha: "aaa", comments: [
            .init(path: "a.swift", body: "x", side: .right, line: 9, startLine: 7), .init(path: "a.swift", body: "y", side: .left, line: 3),
        ]), on: 7)
        try await gitHub.addComment("Hi", on: 7)
        try await gitHub.close(7)
        try await gitHub.reopen(7)
        try await gitHub.reply("Yes", to: thread)
        try await gitHub.setResolved(true, thread)
        try await gitHub.setResolved(false, thread)
        try await gitHub.merge(7, PullRequestMerge(method: .squash, sha: "aaa", title: "T"))
        let bodies = host.bodies
        #expect(bodies[0]["event"] as? String == "REQUEST_CHANGES" && bodies[0]["commit_id"] as? String == "aaa")
        let comments = try #require(bodies[0]["comments"] as? [[String: Any]])
        #expect(comments[0]["start_line"] as? Int == 7 && comments[0]["start_side"] as? String == "RIGHT" && comments[0]["line"] as? Int == 9)
        #expect(comments[1]["start_line"] == nil && comments[1]["side"] as? String == "LEFT")
        #expect(bodies[2]["state"] as? String == "closed" && bodies[3]["state"] as? String == "open")
        #expect(bodies[7]["merge_method"] as? String == "squash" && bodies[7]["sha"] as? String == "aaa" && bodies[7]["commit_message"] == nil)
        #expect(gitHub.refspec(7) == "refs/pull/7/head" && gitHub.context.provider.pullRequestNoun == "Pull Request")
    }

    // MARK: HTTP

    @Test func aSecondReadSendsTheETagAndKeepsTheAnswerFor304() async throws {
        let key = "GET /repos/contoso/app/pulls?direction=desc&page=1&per_page=100&sort=updated&state=open"
        let host = Host([key: .init(body: "[\(Self.pull(1))]", headers: ["ETag": "W/\"1\""])])
        let account = HostingAccount(provider: .github)
        #expect(try await gitHub(host, account: account).list(state: .open, filter: .draft).isEmpty)
        host.answers.withLock { $0[key] = .init(status: 304, body: "") }
        #expect(try await gitHub(host, account: account).list(state: .open, filter: .all).map(\.number) == [1])
        #expect(host.requests.withLock { $0 }.filter { $0.httpMethod == "GET" }.map { $0.value(forHTTPHeaderField: "If-None-Match") } == [nil, "W/\"1\""])
        // Another account must not see it.
        host.requests.withLock { $0 = [] }
        _ = await error { try await gitHub(host).list(state: .open, filter: .all) }
        #expect(host.requests.withLock { $0 }[0].value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func errorsSayWhatToDo() async throws {
        func failure(_ status: Int, _ body: String = "{}", _ headers: [String: String] = [:]) async throws -> PullRequestError? {
            let host = Host(["PUT /repos/contoso/app/pulls/7/merge": .init(status: status, body: body, headers: headers)])
            return await error { try await gitHub(host).merge(7, PullRequestMerge(method: .merge, sha: "a")) } as? PullRequestError
        }
        #expect(try await failure(404) == .notFound)
        #expect(try await failure(409, #"{"message": "Head branch was modified."}"#) == .conflict(message: "Head branch was modified."))
        #expect(try await failure(405, #"{"message": "Not mergeable"}"#) == .validation(message: "Not mergeable"))
        #expect(try await failure(422, #"{"message": "Validation Failed", "errors": [{"message": "No commits between main and x"}]}"#)
            == .validation(message: "Validation Failed\nNo commits between main and x"))
        #expect(try await failure(422, #"{"message": "Validation Failed", "errors": [{"resource": "PullRequest", "field": "head", "code": "invalid"}]}"#)
            == .validation(message: "Validation Failed\nhead: invalid"))
        #expect(try await failure(422, #"{"message": "Unprocessable", "errors": ["Can not approve your own pull request"]}"#)
            == .validation(message: "Unprocessable\nCan not approve your own pull request"))
        #expect(try await failure(502, "<html>") == .server(status: 502))
        #expect(try await failure(403, "{}", ["x-accepted-github-permissions": "contents=write"]) == .missingPermission("contents=write", message: ""))
        #expect(try await failure(403, #"{"message": "Archived"}"#, ["x-oauth-scopes": "gist, repo", "x-accepted-oauth-scopes": "repo"])
            == .missingPermission("", message: "Archived"))
        #expect(try await failure(403, #"{"message": "No"}"#, ["x-oauth-scopes": "gist", "x-accepted-oauth-scopes": "repo"])
            == .missingPermission("repo", message: "No"))
        #expect(PullRequestError.missingPermission("", message: "Archived").description == "The host refused the request.\nArchived")
        #expect(try await failure(403, "{}", ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "2000000000"])
            == .rateLimited(until: Date(timeIntervalSince1970: 2_000_000_000)))
        guard case .rateLimited(let date) = try await failure(403, #"{"message": "You have exceeded a secondary rate limit"}"#) else {
            Issue.record("not rate limited")
            return
        }
        #expect(abs(date.timeIntervalSinceNow - 60) < 5)
    }

    @Test func graphQLErrorsComeWithStatus200() async throws {
        func failure(_ type: String) async throws -> PullRequestError? {
            let host = Host(["query": .init(body: #"{"data": null, "errors": [{"type": "\#(type)", "message": "M"}]}"#)])
            return await error { try await gitHub(host).mergeOptions(7) } as? PullRequestError
        }
        #expect(try await failure("NOT_FOUND") == .notFound)
        #expect(try await failure("FORBIDDEN") == .missingPermission("", message: "M"))
        #expect(try await failure("OTHER") == .validation(message: "M"))
    }

    @Test func offlineAndCancelledAreToldApart() async throws {
        func failure(_ code: URLError.Code) async -> (any Error)? {
            let client = PullRequestClient(host: "github.com", account: nil, token: "") { _ in throw URLError(code) }
            return await error { try await client.get("/user") as [String: String] }
        }
        #expect(await failure(.notConnectedToInternet) as? PullRequestError == .offline)
        #expect(await failure(.cancelled) is CancellationError)
        #expect(await failure(.timedOut) as? PullRequestError == .offline)
        // A change that was sent may have worked.
        func write(_ code: URLError.Code) async -> PullRequestError? {
            let client = PullRequestClient(host: "github.com", account: HostingAccount(provider: .github), token: "t") { _ in throw URLError(code) }
            return await error { try await client.write("PUT", "/x", [:]) } as? PullRequestError
        }
        #expect(await write(.timedOut) == .unconfirmed)
        #expect(await write(.networkConnectionLost) == .unconfirmed)
        #expect(await write(.notConnectedToInternet) == .offline)
    }

    @Test func aRenamedRepositoryIsFollowedOnlyOnItsOwnServer() async throws {
        let path = "GET /repos/contoso/app/pulls/7"
        let host = Host([
            path: .init(status: 301, headers: ["Location": "https://api.github.com/repositories/5/pulls/7"]),
            "GET /repositories/5/pulls/7": .init(body: Self.pull(7)),
        ])
        #expect(try await gitHub(host).get(7).number == 7)
        for target in ["https://evil.example/repositories/5/pulls/7", "http://api.github.com/repositories/5/pulls/7", "https://api.github.com:444/repositories/5/pulls/7"] {
            host.answers.withLock { $0[path] = .init(status: 301, headers: ["Location": target]) }
            host.requests.withLock { $0 = [] }
            #expect(await error { try await gitHub(host).get(7) } as? PullRequestError == .server(status: 301))
            #expect(host.log.count == 1)
        }
    }

    @Test func anEnterpriseServerHasItsOwnAddressesAndPort() async throws {
        let host = Host([
            "GET /api/v3/repos/contoso/app/pulls/7": .init(body: Self.pull(7)),
            Self.decisions: .init(body: #"{"data": {"nodes": [{"id": "PR_7", "reviewDecision": null, "mergeStateStatus": "CLEAN"}]}}"#),
        ])
        let base = "https://github.example.com:8443/contoso/app"
        #expect(try await gitHub(host, source: base, base: base).get(7).reviewDecision == .notRequired)
        #expect(host.requests.withLock { $0.map { $0.url!.absoluteString } } == [
            "https://github.example.com:8443/api/v3/repos/contoso/app/pulls/7", "https://github.example.com:8443/api/graphql",
        ])
    }

    // MARK: Account

    @Test func withoutAnAccountOnlyPublicDataIsRead() async throws {
        let host = Host(["GET /repos/contoso/app/pulls/7": .init(body: Self.pull(7))])
        let gitHub = try gitHub(host, account: nil)
        #expect(try await gitHub.get(7).reviewDecision == nil)
        #expect(host.log.count == 1 && host.requests.withLock { $0[0].value(forHTTPHeaderField: "Authorization") } == nil)
        let failed = await error { try await gitHub.addComment("Hi", on: 7) } as? AccountSignInError
        #expect(failed?.reason == .noAccount && failed?.description.contains("github.com") == true && failed?.account?.provider == .github && host.log.count == 1)
    }

    @Test func sourceIsTheUpstreamOfTheBranchElseOriginElseTheFirstKnownHost() {
        let origin = Remote(name: "origin", url: "git@github.com:me/app.git"), work = Remote(name: "work", url: "git@github.com:contoso/app.git")
        let local = Remote(name: "local", url: "/tmp/x")
        func branch(_ upstream: String) -> Branch { Branch(ref: "refs/heads/a", name: "a", isRemote: false, upstream: "refs/remotes/\(upstream)/a") }
        #expect(PullRequests.source(for: branch("work"), in: [origin, work]) == work)
        #expect(PullRequests.source(for: branch("local"), in: [local, work, origin]) == origin)
        #expect(PullRequests.source(for: nil, in: [local, work]) == work)
        #expect(PullRequests.source(for: nil, in: [local]) == nil)
    }

    @Test func providerUsesTheAccountOfTheRepositoryAndNeverAsksInTheBackground() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-pr-account-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try await Git.run(["init"], in: folder)
        let store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: Tokens())
        let one = HostingAccount(provider: .github, username: "one"), two = HostingAccount(provider: .github, username: "two")
        try store.saveAccounts([one, two])
        for account in [one, two] { try store.saveToken("token-\(account.username)", for: account) }
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let signIn = AccountSignIn(store: store, helperPath: "/x", prompts: .init(
            chooseAccount: { _, _, list in asked.withLock { $0 += 1 }; return list.last }, explainKeychain: { _ in true }
        ))
        // SSH for git, the account for the API. The fork's pull requests are in `upstream`.
        let remotes = [Remote(name: "origin", url: "git@github.com:me/app.git"), Remote(name: "upstream", url: "git@github.com:contoso/app.git")]
        let host = Host(["GET /repos/contoso/app/pulls/7": .init(status: 401)])
        func provider(prompts: Bool) async throws -> (any PullRequestProvider)? {
            try await PullRequests.provider(for: nil, remotes: remotes, allowsPrompts: prompts, in: folder, signIn: signIn, send: host.send)
        }
        #expect((await error { try await provider(prompts: false) } as? AccountSignInError)?.reason == .severalAccounts)
        #expect(asked.withLock { $0 } == 0)
        #expect(try await provider(prompts: true)?.hasAccount == true)
        let quiet = try #require(try await provider(prompts: false))
        #expect(asked.withLock { $0 } == 1 && quiet.context.organization == "contoso")

        // The background leaves an account alone that was refused, until something works again.
        #expect((await error { try await quiet.get(7) } as? AccountSignInError)?.reason == .rejected)
        #expect(host.requests.withLock { $0[0].value(forHTTPHeaderField: "Authorization") } == "Bearer token-two")
        #expect((await error { try await provider(prompts: false) } as? AccountSignInError)?.reason == .rejected)
        host.answers.withLock { $0["GET /repos/contoso/app/pulls/7"] = .init(body: Self.pull(7)) }
        _ = try await provider(prompts: true)?.get(7)
        #expect(try await provider(prompts: false) != nil)

        // Git's Saved Credentials are not for the API.
        try await AccountChoice.save(.savedCredentials, host: "github.com", in: folder)
        #expect(try await provider(prompts: true)?.hasAccount == false)
        let gitLab = [Remote(name: "origin", url: "git@gitlab.com:me/app.git")]
        #expect(try await PullRequests.provider(for: nil, remotes: gitLab, allowsPrompts: true, in: folder, signIn: signIn, send: host.send) == nil)
    }
}
