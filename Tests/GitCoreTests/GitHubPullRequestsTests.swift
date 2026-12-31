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
    fileprivate static func pull(_ number: Int, author: String = "alice", head: String = "contoso/app") -> String {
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
        let host = Host(["GET /repos/contoso/app/pulls?base=main&head=alice:feature/login&state=open": .init(
            body: "[\(Self.pull(1, head: "alice/app-2")), \(Self.pull(2, head: "Alice/app"))]"
        )])
        #expect(try await gitHub(host, source: "git@github.com:alice/app.git").forBranch("feature/login", into: "main")?.number == 2)
        // Only the other fork of the same owner has one.
        #expect(try await gitHub(host, source: "git@github.com:alice/app-3.git").forBranch("feature/login", into: "main") == nil)
        host.answers.withLock { $0 = ["GET /repos/contoso/app/pulls?base=main&head=contoso:a%2Bb&state=open": .init(body: "[\(Self.pull(1))]")] }
        #expect(try await gitHub(host).forBranch("a+b", into: "main") == nil)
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
         "viewerDefaultMergeMethod": "SQUASH", "viewerPermission": "READ", "pullRequest": {"mergeStateStatus": "BLOCKED", "viewerCanMergeAsAdmin": true,
         "headRefOid": "aaa", "viewerCanEnableAutoMerge": true, "viewerCanUpdateBranch": false, "isMergeQueueEnabled": false, "reviewDecision": "REVIEW_REQUIRED",
         "mergeTitle": "M", "mergeBody": "m", "squashTitle": "S", "squashBody": "s"}}}}
        """), "query Rules": .init(body: """
        {"data": {"repository": {"pullRequest": {"baseRef": {"refUpdateRule": {"requiredApprovingReviewCount": 2, "requiredStatusCheckContexts": ["Tests", null],
         "requiresConversationResolution": true}}}}}}
        """)])
        let options = try await gitHub(host).mergeOptions(7)
        #expect(options == .init(
            methods: [.squash, .rebase], preferred: .squash, deletesBranch: true, state: .blocked, canBypass: true, head: "aaa", canMerge: false,
            canAutoMerge: true, reviewDecision: .reviewRequired, rules: .init(approvals: 2, checks: ["Tests"], conversations: true),
            texts: [.merge: .init(title: "M", message: "m"), .squash: .init(title: "S", message: "s")]
        ))
        #expect(options.method(last: "rebase") == .rebase && options.method(last: "merge") == .squash && options.method(last: nil) == .squash)
        // The rules are only a help.
        host.answers.withLock { $0["query Rules"] = nil }
        #expect(try await gitHub(host).mergeOptions(7).rules == nil)
    }

    @Test func turnsAutoMergeOnAndOffAndDeletesTheBranch() async throws {
        let done = Host.Answer(body: #"{"data": {}}"#)
        let host = Host([
            "GET /repos/contoso/app/pulls/7": .init(body: Self.replacing(#""auto_merge": {"merge_method": "squash"}"#, head: "contoso/app")),
            Self.decisions: .init(body: #"{"data": {"nodes": []}}"#),
            "mutation($input:EnablePullRequestAutoMergeInput!)": done, "mutation($input:DisablePullRequestAutoMergeInput!)": done,
            "mutation($input:UpdatePullRequestBranchInput!)": done, "DELETE /repos/contoso/app/git/refs/heads/fix/a%231": .init(status: 204, body: ""),
        ])
        let gitHub = try gitHub(host), item = try await gitHub.get(7)
        #expect(item.isAutoMergeOn)
        try await gitHub.setAutoMerge(PullRequestMerge(method: .squash, sha: "abc", title: "T", message: "M"), on: item)
        let input = try #require((host.bodies.last?["variables"] as? [String: Any])?["input"] as? [String: String])
        #expect(input == ["pullRequestId": item.hostID, "mergeMethod": "SQUASH", "expectedHeadOid": "abc", "commitHeadline": "T", "commitBody": "M"])
        try await gitHub.setAutoMerge(nil, on: item)
        try await gitHub.updateBranch(item)
        try await gitHub.deleteBranch("fix/a#1")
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

    @Test func choicesAreEmptyWithoutRightsAndLeaveTheUserOutOfTheReviewers() async throws {
        let one = "/repos/contoso/app", page = "?page=1&per_page=100"
        let host = Host([
            "GET \(one)": .init(body: #"{"permissions": {"push": false, "triage": true}}"#), "GET /user": .init(body: #"{"login": "bob"}"#),
            "GET \(one)/assignees\(page)": .init(body: #"[{"login": "alice"}, {"login": "bob"}]"#), "GET \(one)/labels\(page)": .init(status: 403),
        ])
        let choices = try await gitHub(host).choices()
        #expect(choices.assignees.map(\.login) == ["alice", "bob"] && choices.reviewers.map(\.login) == ["alice"] && choices.labels.isEmpty)
        host.answers.withLock { $0["GET \(one)"] = .init(body: #"{"permissions": {"push": false}}"#) }
        #expect(try await gitHub(host).choices() == PullRequestChoices())
    }

    @Test func updateSendsOnlyWhatChanged() async throws {
        let one = "/repos/contoso/app/pulls/7"
        let host = Host([
            "GET \(one)": .init(body: Self.pull(7)), "PATCH \(one)": .init(), "POST \(one)/requested_reviewers": .init(status: 201),
            "DELETE \(one)/requested_reviewers": .init(), "PUT /repos/contoso/app/issues/7/labels": .init(body: "[]"),
            "PATCH /repos/contoso/app/issues/7": .init(),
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
        host.requests.withLock { $0 = [] }
        _ = try await gitHub.update(item, PullRequestChange(assignees: ["dave"]))
        #expect(host.log.first == "PATCH /repos/contoso/app/issues/7" && host.bodies[0]["assignees"] as? [String] == ["dave"])
    }

    @Test func sendsReviewsCommentsStatesAndMerges() async throws {
        let one = "/repos/contoso/app/pulls/7"
        let host = Host([
            "POST \(one)/reviews": .init(), "POST /repos/contoso/app/issues/7/comments": .init(status: 201), "PATCH \(one)": .init(), "PUT \(one)/merge": .init(),
            "mutation($input:AddPullRequestReviewThreadReplyInput!){addPullRequestReviewThreadReply": .init(body: #"{"data": {}}"#),
            "mutation($input:ResolveReviewThreadInput!){resolveReviewThread": .init(body: #"{"data": {}}"#),
            "mutation($input:UnresolveReviewThreadInput!){unresolveReviewThread": .init(body: #"{"data": {}}"#),
            "mutation($input:MarkFileAsViewedInput!){markFileAsViewed": .init(body: #"{"data": {}}"#),
            "mutation($input:UnmarkFileAsViewedInput!){unmarkFileAsViewed": .init(body: #"{"data": {}}"#),
            "GET \(one)": .init(body: Self.pull(7)), Self.decisions: .init(body: #"{"data": {"nodes": []}}"#),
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
        let pull = try await gitHub.get(7)
        try await gitHub.setViewed(true, "a b.swift", on: pull)
        try await gitHub.setViewed(false, "a b.swift", on: pull)
        #expect(host.bodies.last?["variables"].map { "\($0)" }?.contains("PR_7") == true)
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

/// What the sidebar shows, and when it asks.
@Suite("Pull request list")
struct PullRequestListTests {
    private static let now = try! Date("2026-02-10T00:00:00Z", strategy: .iso8601)
    private static func page(_ state: String, _ number: Int = 1) -> String {
        "GET /repos/contoso/app/pulls?direction=desc&page=\(number)&per_page=100&sort=updated&state=\(state)"
    }
    private static let origin = [Remote(name: "origin", url: "https://github.com/contoso/app.git")]
    private let context = GitHostingService.hostingContext(for: "https://github.com/contoso/app")!

    /// A repository with these accounts.
    private func refresh(
        _ filter: PullRequestListFilter, _ host: Host, from list: PullRequestList = PullRequestList(), accounts: Int = 1
    ) async throws -> PullRequestList {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-pr-list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await Git.run(["init"], in: folder)
        let store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: Tokens())
        let all = (0..<accounts).map { HostingAccount(provider: .github, username: "user\($0)") }
        try store.saveAccounts(all)
        for account in all { try store.saveToken("secret", for: account) }
        let signIn = AccountSignIn(store: store, helperPath: "/x", prompts: .init(
            chooseAccount: { _, _, _ in Issue.record("asked in the background"); return nil }, explainKeychain: { _ in Issue.record("asked"); return false }
        ))
        return try await list.refreshed(filter, for: nil, remotes: Self.origin, in: folder, signIn: signIn, now: Self.now, send: host.send)
    }

    @Test func showsChecksAndReviewsAndFiltersForMe() async throws {
        let host = Host([
            Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1)), \(GitHubPullRequestsTests.pull(2, author: "carol"))]"),
            "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id review": .init(body: #"{"data": {"nodes": [{"id": "PR_1", "reviewDecision": "APPROVED"}]}}"#),
            "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id commits": .init(body: """
            {"data": {"nodes": [{"id": "PR_1", "commits": {"nodes": [{"commit": {"statusCheckRollup": {"state": "FAILURE"}}}]}},
            {"id": "PR_2", "commits": {"nodes": [{"commit": {"statusCheckRollup": null}}]}}]}}
            """),
            "GET /user": .init(body: #"{"login": "carol"}"#),
        ])
        var list = try await refresh(.open, host)
        #expect(list.items(for: .open).map(\.checks) == [.failing, nil] && list.open.map(\.reviewDecision) == [.approved, nil])
        #expect(list.notice(for: .open, on: context) == nil && !host.log.contains("GET /user"))
        // The login is not known yet, so this filter asks although the list is new.
        #expect(list.step(for: .open, changed: nil, now: Self.now + 29) == .skip && list.step(for: .open, changed: nil, now: Self.now + 30) == .ask)
        #expect(list.step(for: .draft, changed: nil, now: Self.now) == .skip && list.step(for: .mine, changed: nil, now: Self.now) == .ask && list.step(for: .recentlyClosed, changed: nil, now: Self.now) == .ask)
        list = try await refresh(.mine, host, from: list)
        #expect(list.items(for: .mine).map(\.number) == [2] && list.items(for: .reviewRequested).count == 2 && list.items(for: .draft).isEmpty)
        #expect(list.step(for: .assigned, changed: nil, now: Self.now) == .skip && list.open.count == 2)
    }

    @Test func aChangeWaitsForTheHostAndTheLastAnswer() async throws {
        let host = Host([Self.page("open"): .init(body: "[]")])
        let list = try await refresh(.open, host), now = Self.now
        #expect(PullRequestList().step(for: .open, changed: now, now: now) == .ask)
        #expect(list.step(for: .open, changed: now + 1, now: now + 1) == .wait(until: now + 30))
        #expect(list.step(for: .open, changed: now + 29, now: now + 29) == .wait(until: now + 32))
        #expect(list.step(for: .open, changed: now + 40, now: now + 40) == .wait(until: now + 43))
        #expect(list.step(for: .open, changed: now + 40, now: now + 43) == .ask)
        #expect(list.isLoaded(for: .open) && !list.isLoaded(for: .mine) && !list.isLoaded(for: .recentlyClosed))
        // By this clock the host's time is over.
        host.answers.withLock { $0[Self.page("open")] = .init(status: 403, headers: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "1000"]) }
        let limited = try await refresh(.open, host, from: list)
        #expect(limited.step(for: .open, changed: nil, now: now) == .wait(until: now + 60))
    }

    @Test func keepsChecksAndReviewsWhenOnlyTheirRequestFails() async throws {
        let reviews = "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id review", checks = "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id commits"
        let host = Host([
            Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1))]"),
            reviews: .init(body: #"{"data": {"nodes": [{"id": "PR_1", "reviewDecision": "APPROVED"}]}}"#),
            checks: .init(body: #"{"data": {"nodes": [{"id": "PR_1", "commits": {"nodes": [{"commit": {"statusCheckRollup": {"state": "FAILURE"}}}]}}]}}"#),
        ])
        let first = try await refresh(.open, host)
        host.answers.withLock { ($0[reviews], $0[checks]) = (.init(status: 502), .init(status: 502)) }
        let second = try await refresh(.open, host, from: first)
        #expect(second.open.first?.checks == .failing && second.open.first?.reviewDecision == .approved)
        // The checks of another commit say nothing about this one.
        host.answers.withLock { $0[Self.page("open")] = .init(body: "[\(GitHubPullRequestsTests.pull(1).replacingOccurrences(of: "aaa", with: "ccc"))]") }
        let pushed = try await refresh(.open, host, from: second)
        #expect(pushed.open.first?.checks == nil && pushed.open.first?.reviewDecision == .approved)
    }

    /// GitHub refuses a whole GraphQL answer when the token may not read the checks.
    @Test func hiddenChecksDoNotHideTheReviews() async throws {
        let list = try await refresh(.open, Host([
            Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1))]"),
            "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id review": .init(body: #"{"data": {"nodes": [{"id": "PR_1", "reviewDecision": "CHANGES_REQUESTED"}]}}"#),
            "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{id commits": .init(body: #"{"data": null, "errors": [{"type": "FORBIDDEN", "message": "no"}]}"#),
        ]))
        #expect(list.open.first?.checks == nil && list.open.first?.reviewDecision == .changesRequested && list.notice(for: .open, on: context) == nil)
    }

    @Test func recentlyClosedStopsAtTwoWeeks() async throws {
        func closed(_ number: Int, _ closed: String, updated: String) -> String {
            GitHubPullRequestsTests.pull(number).replacingOccurrences(of: #""state": "open""#, with: #""state": "closed", "closed_at": "\#(closed)""#)
                .replacingOccurrences(of: "2026-02-02T03:04:05Z", with: updated)
        }
        let host = Host([
            Self.page("open"): .init(body: "[]"),
            // The second was only commented on, the third is older, so the next page is not asked for.
            Self.page("closed"): .init(body: "[\(closed(1, "2026-02-08T00:00:00Z", updated: "2026-02-09T00:00:00Z")), \(closed(2, "2026-01-02T00:00:00Z", updated: "2026-02-08T00:00:00Z")), \(closed(3, "2026-01-01T00:00:00Z", updated: "2026-01-02T00:00:00Z"))]", headers: ["Link": "<x>; rel=\"next\""]),
        ])
        let list = try await refresh(.recentlyClosed, host)
        #expect(list.items(for: .recentlyClosed).map(\.number) == [1] && list.notice(for: .recentlyClosed, on: context) == nil && host.log.count == 2)
    }

    @Test func aFailureKeepsTheListAndSaysWhy() async throws {
        let host = Host([Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1))]")])
        let first = try await refresh(.open, host)
        func answer(_ answer: Host.Answer) async throws -> PullRequestList {
            host.answers.withLock { $0[Self.page("open")] = answer }
            return try await refresh(.open, host, from: first)
        }
        func text(_ list: PullRequestList) -> String { list.notice(for: .open, on: context)?.text ?? "" }

        let limited = try await answer(.init(status: 403, headers: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "4000000000"]))
        #expect(limited.open.count == 1 && text(limited).hasPrefix("GitHub limit reached, retrying at "))
        #expect(limited.retry == Date(timeIntervalSince1970: 4_000_000_000) && limited.step(for: .mine, changed: nil, now: Self.now) == .wait(until: limited.retry!))
        #expect(limited.step(for: .open, changed: nil, now: Date(timeIntervalSince1970: 4_000_000_001)) == .ask)

        let scope = try await answer(.init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#, headers: ["x-accepted-github-permissions": "pull_requests=read"]))
        #expect(text(scope) == "This token cannot read pull requests. Add the Pull requests permission.")
        // An error is worth another try at once.
        #expect(scope.open.count == 1 && scope.step(for: .open, changed: nil, now: Self.now) == .ask)
        #expect(text(try await answer(.init(status: 500))).contains("HTTP 500"))
        let rejected = try await answer(.init(status: 401))
        guard case .signIn(let error) = rejected.notice(for: .open, on: context) else { Issue.record("no sign-in"); return }
        #expect(error.reason == .rejected)
        let hidden = try await answer(.init(status: 404))
        #expect(text(hidden) == "The repository was not found, or this account can’t see it.")

        func offline(_ list: PullRequestList) async throws -> String {
            text(try await list.refreshed(.open, for: nil, remotes: Self.origin, in: FileManager.default.temporaryDirectory, signIn: nil, send: { _ in throw URLError(.notConnectedToInternet) }))
        }
        #expect(try await offline(first) == "Offline, showing the last list")
        #expect(try await offline(PullRequestList()) == "Offline")
    }

    @Test func withoutAnAccountOnlyPublicRepositoriesHaveAList() async throws {
        let open = Host([Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1))]")])
        let list = try await refresh(.open, open, accounts: 0)
        #expect(list.open.count == 1 && list.notice(for: .open, on: context) == nil && open.log.count == 1)
        let mine = try await refresh(.mine, open, from: list, accounts: 0)
        #expect(mine.notice(for: .mine, on: context)?.text == "Connect your GitHub account to see pull requests." && mine.open.count == 1)
        #expect(mine.step(for: .mine, changed: nil, now: Self.now) == .skip)
        let hidden = try await refresh(.open, Host([:]), accounts: 0)
        guard case .connect(let account) = hidden.notice(for: .open, on: context) else { Issue.record("no account asked for"); return }
        #expect(account.provider == .github && account.host == "github.com")
    }

    @Test func severalAccountsAreNotAskedAbout() async throws {
        let host = Host([:])
        let list = try await refresh(.open, host, accounts: 2)
        guard case .signIn(let error) = list.notice(for: .open, on: context) else { Issue.record("no notice"); return }
        #expect(error.reason == .severalAccounts && host.log.isEmpty)
    }

    @Test func badgesFollowTheRepositoryNotOnlyTheName() async throws {
        let list = try await refresh(.open, Host([Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1)), \(GitHubPullRequestsTests.pull(2, head: "Alice/App"))]")]))
        func local(_ name: String, _ upstream: String = "") -> Branch { Branch(ref: "refs/heads/\(name)", name: name, isRemote: false, upstream: upstream) }
        func remote(_ name: String) -> Branch { Branch(ref: "refs/remotes/\(name)", name: name, isRemote: true) }
        func numbers(_ branches: [Branch], _ remotes: [Remote]) -> [String: Int] { list.byBranch(branches, remotes: remotes, on: context).mapValues(\.number) }
        let alice = Remote(name: "alice", url: "git@github.com:alice/app.git"), other = Remote(name: "other", url: "https://gitlab.com/contoso/app.git")
        #expect(numbers([
            remote("origin/feature/login"), remote("alice/feature/login"), remote("other/feature/login"), remote("origin/main"),
            local("mine", "refs/remotes/alice/feature/login"), local("feature/login", "refs/remotes/other/feature/login"), local("main", "refs/remotes/origin/main"),
        ], Self.origin + [alice, other]) == ["refs/remotes/origin/feature/login": 1, "refs/remotes/alice/feature/login": 2, "refs/heads/mine": 2])
        // Pushed without an upstream.
        #expect(numbers([local("feature/login")], Self.origin + [other]) == ["refs/heads/feature/login": 1])
        #expect(numbers([local("feature/login")], [other]).isEmpty)
        // A remote that pushes to a fork.
        let fork = Remote(name: "fork", url: "https://gitlab.com/x/y.git", pushURL: "https://github.com/alice/app.git")
        #expect(numbers([local("a", "refs/remotes/fork/feature/login")], [fork]) == ["refs/heads/a": 2])
        // The remote still has the name from before the repository was renamed.
        let old = [Remote(name: "origin", url: "https://github.com/contoso/old.git")], renamed = GitHostingService.hostingContext(for: old[0].url)!
        #expect(list.byBranch([remote("origin/feature/login")], remotes: old, on: renamed).values.map(\.number) == [1])
        #expect(list.byHead.mapValues(\.number) == ["aaa": 1])
    }

    @Test func onlyHostsWithAnAdapterHaveASection() {
        func context(_ url: String) -> GitHostingContext? { PullRequests.context(for: nil, remotes: [Remote(name: "origin", url: url)]) }
        #expect(context("git@github.com:contoso/app.git")?.fullName == "contoso/app")
        for url in ["/tmp/app.git", "https://git.example.com/app.git", "https://gitlab.com/contoso/app.git", "https://dev.azure.com/contoso/a/_git/b"] {
            #expect(context(url) == nil)
        }
        let fork = [Remote(name: "origin", url: "https://github.com/me/app"), Remote(name: "upstream", url: "https://github.com/contoso/app")]
        #expect(PullRequests.context(for: nil, remotes: fork)?.organization == "contoso")
    }

    @Test func aRowIsReadWithItsStates() async throws {
        let host = Host([Self.page("open"): .init(body: "[\(GitHubPullRequestsTests.pull(1).replacingOccurrences(of: #""draft": false"#, with: #""draft": true"#))]")])
        var item = try #require(try await refresh(.open, host, accounts: 0).open.first)
        item.checks = .failing
        item.reviewDecision = .changesRequested
        #expect(item.spokenDescription.hasPrefix("Pull request 1, Fix login, by alice, draft, checks failing, changes requested, updated "))
        #expect(SearchFilters.filterPullRequests([item], query: " #1 ").count == 1 && SearchFilters.filterPullRequests([item], query: "ALICE").count == 1)
        #expect(SearchFilters.filterPullRequests([item], query: "feature/log").count == 1 && SearchFilters.filterPullRequests([item], query: "bob").isEmpty)
    }

    @Test func theFilterIsKeptAndAnUnknownOneIsOpen() throws {
        var state = RepoUIState()
        state.pullRequestFilter = .mine
        #expect(try JSONDecoder().decode(RepoUIState.self, from: JSONEncoder().encode(state)).pullRequestFilter == .mine)
        #expect(try JSONDecoder().decode(RepoUIState.self, from: Data(#"{"pullRequestFilter": "later"}"#.utf8)).pullRequestFilter == .open)
        #expect(try JSONDecoder().decode(RepoUIState.self, from: Data("{}".utf8)).pullRequestFilter == .open)
    }
}

@Suite("Pull request page")
struct PullRequestDetailTests {
    private static let timeline = "GET /repos/contoso/app/issues/7/timeline?page=1&per_page=100"
    private static let runs = "GET /repos/contoso/app/commits/aaa/check-runs?page=1&per_page=100"
    private static let threads = "query($owner:String!,$name:String!,$number:Int!,$after"
    private static let access = "query($owner:String!,$name:String!,$number:Int!){viewer"
    private static let issues = "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){closing"

    private func thread(_ comments: String) -> String {
        """
        {"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage": false, "endCursor": null}, "nodes": [
         {"id": "T1", "isResolved": false, "isOutdated": false, "path": "a.swift", "diffSide": "RIGHT", "line": 12, "startLine": null, "originalLine": 10,
          "comments": {"nodes": [\(comments)]}}]}}}}}
        """
    }
    private func comment(_ id: String, _ login: String) -> String {
        """
        {"id": "\(id)", "body": "Why?", "createdAt": "2026-01-03T12:00:00Z", "url": null, "diffHunk": "@@ -1,2 +1,3 @@\\n a\\n-b\\n+c\\n+d", "author": {"login": "\(login)"}}
        """
    }
    private var events: String {
        """
        {"event": "committed", "node_id": "C1", "sha": "a1", "message": "Fix\\n\\nBody", "author": {"name": "Alice"}, "committer": {"date": "2026-01-01T00:00:00Z"}},
        {"event": "committed", "node_id": "C2", "sha": "a2", "message": "More", "author": {"name": "Alice"}, "committer": {"date": "2026-02-01T00:00:00Z"}},
        {"event": "labeled", "node_id": "E1", "actor": {"login": "alice"}, "label": {"name": "bug"}, "created_at": "2026-01-02T00:00:00Z"},
        {"event": "review_requested", "node_id": "E2", "actor": {"login": "alice"}, "requested_reviewer": {"login": "carol"}, "created_at": "2026-01-02T00:00:00Z"},
        {"event": "review_requested", "node_id": "E3", "actor": {"login": "alice"}, "requested_team": {"name": "Core"}, "created_at": "2026-01-02T00:00:00Z"},
        {"event": "reviewed", "node_id": "R1", "state": "approved", "body": "", "user": {"login": "bob"}, "submitted_at": "2026-01-03T00:00:00Z"},
        {"event": "reviewed", "node_id": "R2", "state": "commented", "body": null, "user": {"login": "bob"}, "submitted_at": "2026-01-03T12:00:00Z"},
        {"event": "reviewed", "node_id": "R4", "state": "commented", "body": "", "commit_id": "a1", "user": {"login": "carol"}, "submitted_at": "2026-01-03T13:00:00Z"},
        {"event": "reviewed", "node_id": "R3", "state": "commented", "body": "Mine", "user": {"login": "alice"}, "submitted_at": "2026-01-04T00:00:00Z"},
        {"event": "renamed", "node_id": "E4", "actor": {"login": "alice"}, "rename": {"from": "A", "to": "B"}, "created_at": "2026-01-05T00:00:00Z"},
        {"event": "merged", "node_id": "E5", "actor": {"login": "bob"}, "commit_id": "0123456789", "created_at": "2026-01-06T00:00:00Z"},
        {"event": "closed", "node_id": "E6", "actor": {"login": "bob"}, "created_at": "2026-01-06T00:00:00Z"}
        """
    }
    private func host() -> Host {
        Host([
            "GET /repos/contoso/app/pulls/7": .init(body: GitHubPullRequestsTests.pull(7).replacingOccurrences(of: #""body": null"#, with: #""body": "A\r\nB", "commits": 2"#)),
            Self.timeline: .init(body: "[\(events)]"),
            Self.threads: .init(body: thread(comment("M1", "bob"))),
            Self.access: .init(body: #"{"data": {"viewer": {"login": "carol"}, "repository": {"pullRequest": {"viewerCanUpdate": true, "viewerCanClose": true, "viewerCanReopen": false}}}}"#),
            Self.issues: .init(body: """
            {"data": {"repository": {"pullRequest": {"closingIssuesReferences": {"nodes": [null,
             {"number": 3, "title": "Crash", "url": "https://github.com/contoso/app/issues/3", "repository": {"nameWithOwner": "Contoso/App"}},
             {"number": 4, "title": "Slow", "url": "https://github.com/contoso/web/issues/4", "repository": {"nameWithOwner": "contoso/web"}}]}}}}}
            """),
            Self.runs: .init(body: """
            {"check_runs": [{"name": "Lint", "status": "completed", "conclusion": "success", "started_at": "2026-01-01T00:00:00Z", "completed_at": "2026-01-01T00:01:05Z"},
             {"name": "Tests", "status": "in_progress", "conclusion": null}, {"name": "Build", "status": "completed", "conclusion": "failure"}]}
            """),
            "GET /repos/contoso/app/commits/aaa/status?page=1&per_page=100": .init(body: #"{"statuses": []}"#),
        ])
    }
    private func load(_ host: Host, account: Bool = true, after old: PullRequestDetail? = nil) async throws -> PullRequestDetail {
        let context = GitHostingService.hostingContext(for: "https://github.com/contoso/app")!
        let provider = GitHubPullRequests(
            context: context, source: context, repository: "contoso/app",
            client: PullRequestClient(host: "github.com", account: account ? HostingAccount(provider: .github) : nil, token: "secret", send: host.send)
        )
        return try await PullRequestDetail.load(7, from: provider, after: old)
    }

    @Test func putsThePageTogether() async throws {
        let detail = try await load(host())
        #expect(detail.items.map(\.id) == ["commits C1", "E1", "E2", "E3", "R1", "T1", "R3", "E4", "E5"])
        let sentences = detail.items.compactMap { if case .event(let event) = $0 { event.sentence } else { nil } }
        #expect(sentences == [
            "added the label bug", "requested a review from carol", "requested a review from Core", "approved these changes", "reviewed",
            "changed the title from “A” to “B”", "merged this pull request as 0123456",
        ])
        // Bob's later comment keeps the approval, Alice wrote the pull request, and Carol has been asked.
        #expect(detail.reviewers.map(\.name) == ["bob", "carol", "Core"] && detail.reviewers.map(\.review) == [.approved, nil, nil])
        #expect(detail.issues.map(\.reference) == ["#3", "contoso/web#4"] && detail.access?.login == "carol" && detail.pullRequest.commitCount == 2)
        #expect(detail.reviewed == "a1")
        #expect(detail.checks?.summary == "1 failing, 1 pending, 1 passing" && detail.checks?.state == .failing && detail.checksNotice == nil)
        #expect(detail.checks?.sorted.map(\.name) == ["Build", "Tests", "Lint"] && detail.checks?.sorted.map(\.duration) == [nil, nil, "1m 5s"])
        guard case .thread(let thread) = detail.items[5] else { Issue.record("no thread"); return }
        #expect(thread.place == "a.swift:12" && thread.diffLines(3).map(\.content) == ["b", "c", "d"] && thread.diffLines().map(\.type) == [.normal, .deleted, .added, .added])
    }

    @Test func tellsWhatBlocksAMerge() async throws {
        let detail = try await load(host())
        func kinds(_ state: PullRequest.MergeState, sha: String = "aaa", _ change: (inout PullRequestMergeOptions) -> Void = { _ in }) -> [PullRequestBlocker.Kind] {
            var options = PullRequestMergeOptions(methods: [.merge], preferred: nil, deletesBranch: false, state: state, canBypass: false, head: "aaa")
            change(&options)
            return options.blockers(detail, sha: sha).map(\.kind)
        }
        // A failed check that is not required does not stop it.
        #expect(kinds(.clean).isEmpty && kinds(.conflicts) == [.conflicts] && kinds(.unknown) == [.unknown])
        #expect(kinds(.clean, sha: "old") == [.newCommits])
        #expect(kinds(.clean) { ($0.canMerge, $0.usesQueue) = (false, true) } == [.permission, .queue])
        // Without the rules any check can be the reason.
        #expect(kinds(.blocked) == [.failingChecks, .pendingChecks])
        #expect(kinds(.blocked) { $0.rules = .init(approvals: 0, checks: ["Lint"], conversations: false) } == [.rule])
        #expect(kinds(.behind) { $0.rules = .init(approvals: 0, checks: [], conversations: false) } == [.behind])

        var options = PullRequestMergeOptions(methods: [], preferred: nil, deletesBranch: false, state: .blocked, canBypass: false, head: "aaa")
        (options.reviewDecision, options.rules) = (.reviewRequired, .init(approvals: 2, checks: ["Tests", "Deploy", "Build"], conversations: true))
        let blockers = options.blockers(detail, sha: "aaa")
        #expect(blockers.map(\.text) == [
            "Needs \(2 - detail.reviewers.count { $0.review == .approved }) more \(detail.reviewers.contains { $0.review == .approved } ? "approval" : "approvals").",
            "Failed: Build", "Not finished: Tests, Deploy", "1 conversation is not resolved.",
        ])
        #expect(blockers.allSatisfy(\.isRule) && options.method(last: "merge") == nil)
    }

    @Test func onlyABranchWithoutOtherCommitsIsLeftOver() async throws {
        let item = try await load(host()).pullRequest
        func branch(_ name: String, _ head: String, to upstream: String, isCurrent: Bool = false, ahead: Int = 0) -> Branch {
            Branch(ref: "refs/heads/\(name)", name: name, isRemote: false, isCurrent: isCurrent, upstream: "refs/remotes/\(upstream)", ahead: ahead, head: head)
        }
        #expect(!item.isFromFork)
        let source = branch("mine", item.source.sha, to: "origin/\(item.source.name)")
        #expect(item.leftoverBranch(in: [source], remote: "origin")?.name == "mine")
        #expect(item.leftoverBranch(in: [branch("mine", "more", to: "origin/\(item.source.name)")], remote: "origin") == nil)
        #expect(item.leftoverBranch(in: [source], remote: "other") == nil)
        let main = item.target.name
        #expect(item.targetBranch(in: [branch("a", "1", to: "origin/\(main)", ahead: 1), branch("b", "1", to: "origin/\(main)")], remote: "origin")?.name == "b")
        #expect(item.targetBranch(in: [branch("a", "1", to: "origin/\(main)", isCurrent: true, ahead: 1)], remote: "origin")?.name == "a")
        #expect(item.targetBranch(in: [branch("a", "1", to: "origin/x")], remote: "origin") == nil)
    }

    @Test func authorsOnlyCommentAndNobodyReviewsWithoutAnAccount() async throws {
        let host = host()
        #expect(try await load(host).verdicts == [.comment, .approve, .requestChanges])
        #expect(try await load(host, account: false).verdicts.isEmpty)
        host.answers.withLock { $0[Self.access]?.body.replace("carol", with: "alice") }
        #expect(try await load(host).verdicts == [.comment])
        host.answers.withLock { $0["GET /repos/contoso/app/pulls/7"]?.body.replace("\"state\": \"open\"", with: "\"state\": \"closed\"") }
        #expect(try await load(host).verdicts.isEmpty)
        #expect(PullRequestReview.isComplete(.approve, body: "") && !PullRequestReview.isComplete(.requestChanges, body: " \n") && PullRequestReview.isComplete(.comment, body: "a"))
    }

    @Test func aPublicPullRequestNeedsNoAccount() async throws {
        let host = host(), detail = try await load(host, account: false)
        #expect(!detail.hasAccount && detail.access == nil && detail.issues.isEmpty && detail.items.count == 8 && !host.log.contains { $0.hasPrefix("POST") })
    }

    @Test func whatTheTokenMayNotReadDoesNotHideTheRest() async throws {
        let host = host(), first = try await load(host)
        let refused = Host.Answer(body: #"{"data": null, "errors": [{"type": "FORBIDDEN", "message": "no"}]}"#)
        host.answers.withLock { ($0[Self.issues], $0[Self.access], $0[Self.runs]) = (refused, refused, .init(status: 502)) }
        let second = try await load(host, after: first)
        #expect(second.issues.isEmpty && second.access == nil && second.items.count == 9)
        #expect(second.checks == first.checks && second.checksNotice == "The checks could not be loaded.")
        host.answers.withLock { $0[Self.runs] = .init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#) }
        #expect(try await load(host).checksNotice == "This token may not read all checks.")
        host.answers.withLock { $0["GET /repos/contoso/app/pulls/7"] = .init(status: 404) }
        await #expect(throws: PullRequestError.notFound) { try await load(host) }
    }

    @Test func commentsOnLinesComeBeforeTheCommitsThatAnswerThem() async throws {
        let host = host()
        let commit = #"{"event": "committed", "node_id": "C9", "sha": "a9", "message": "Answer", "author": {"name": "Alice"}, "committer": {"date": "2026-01-02T00:00:00Z"}}"#
        host.answers.withLock { $0[Self.timeline] = .init(body: "[\(events.components(separatedBy: "\n").filter { $0.contains("C1") || $0.contains("R2") }.joined()) \(commit)]") }
        let detail = try await load(host)
        #expect(detail.items.map(\.id) == ["commits C1", "T1", "commits C9"])
        #expect(detail.isFresh(now: detail.loaded + 29) && !detail.isFresh(now: detail.loaded + 30))
    }

    @Test func newsIsWhatOthersWrote() async throws {
        let host = host(), first = try await load(host)
        @Sendable func said(_ id: String, _ login: String) -> String {
            #"{"event": "commented", "node_id": "\#(id)", "body": "Hi", "user": {"login": "\#(login)"}, "created_at": "2026-01-07T00:00:00Z"}"#
        }
        host.answers.withLock {
            $0[Self.timeline] = .init(body: "[\(events), \(said("I1", "bob")), \(said("I2", "carol")), \(events.components(separatedBy: "\n").last!.replacingOccurrences(of: "E6", with: "E7"))]")
            $0[Self.threads] = .init(body: thread("\(comment("M1", "bob")), \(comment("M2", "alice"))"))
        }
        let second = try await load(host, after: first)
        #expect(second.news(since: first) == ["T1", "I1"] && second.news(since: second).isEmpty)
    }

    @Test func anEditSendsOnlyWhatChangedAndFindsConflicts() async throws {
        let opened = PullRequestText(try await load(host()).pullRequest)
        #expect(opened.body == "A\nB" && opened.change(from: opened) == nil)
        var mine = opened, theirs = opened
        mine.title = "New"
        #expect(mine.change(from: opened)?.title == "New" && mine.change(from: opened)?.body == nil)
        theirs.body = "Other"
        #expect(!mine.conflicts(with: theirs, opened: opened))
        theirs.title = "New"
        #expect(!mine.conflicts(with: theirs, opened: opened))
        theirs.title = "Else"
        #expect(mine.conflicts(with: theirs, opened: opened))
        let kept = mine.moved(from: opened, to: theirs)
        #expect(kept.title == "New" && kept.body == "Other" && kept.change(from: theirs)?.body == nil)
        mine.body = "Rewritten"
        theirs.body = opened.body
        let given = mine.yielding(to: theirs, opened: opened)
        #expect(given.title == "Else" && given.body == "Rewritten")
        mine.title = " "
        #expect(!mine.isValid && theirs.isValid)
    }
}
