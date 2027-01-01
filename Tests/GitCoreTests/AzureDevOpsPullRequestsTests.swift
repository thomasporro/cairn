import Foundation
@testable import GitCore
import os
import Testing

/// The answers have the shape of Microsoft's documentation and of recorded ones, with invented names.
@Suite("Azure DevOps pull requests")
struct AzureDevOpsPullRequestsTests {
    private static let root = "/contoso/My%20App/_apis/git/repositories/app"
    private static let alice = "aaaaaaaa-0000-0000-0000-000000000001", bob = "bbbbbbbb-0000-0000-0000-000000000002", core = "cccccccc-0000-0000-0000-000000000003"

    private static func person(_ id: String, _ name: String, _ more: String = "") -> String {
        #"{"id": "\#(id)", "displayName": "\#(name)", "uniqueName": "\#(name.lowercased())@contoso.example"\#(more)}"#
    }

    private static func pull(_ number: Int, _ changes: String = "", reviewers: String = "") -> String {
        var all = try! JSONSerialization.jsonObject(with: Data("""
        {"pullRequestId": \(number), "codeReviewId": \(number), "status": "active", "isDraft": false, "title": "Fix login", "description": "Text", "createdBy": \(person(alice, "Alice")),
         "creationDate": "2026-02-18T04:35:01.9643061Z", "sourceRefName": "refs/heads/feature/login", "targetRefName": "refs/heads/main", "mergeStatus": "succeeded",
         "lastMergeSourceCommit": {"commitId": "aaa"}, "lastMergeTargetCommit": {"commitId": "bbb"}, "reviewers": [\(reviewers)],
         "labels": [{"id": "1", "name": "bug", "active": true}, {"id": "2", "name": "old", "active": false}],
         "repository": {"id": "R", "name": "app", "project": {"id": "P", "name": "My App"}}}
        """.utf8)) as! [String: Any]
        all.merge(try! JSONSerialization.jsonObject(with: Data("{\(changes)}".utf8)) as! [String: Any]) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: all), as: UTF8.self)
    }

    private static func policy(_ type: String, _ status: String, _ settings: String = "{}", isBlocking: Bool = true, context: String = "null") -> String {
        """
        {"evaluationId": "E", "status": "\(status)", "startedDate": "2026-02-18T04:35:01.96Z", "completedDate": "2026-02-18T04:36:01Z", "context": \(context),
         "configuration": {"isEnabled": true, "isBlocking": \(isBlocking), "type": {"id": "\(type)", "displayName": "Some rule"}, "settings": \(settings)}}
        """
    }
    private static let approvals = "fa4e907d-c16b-4a4c-9dfa-4906e5d171dd", build = "0609b952-1397-4640-95ec-e00a01b2c241"
    private static func list(_ items: String...) -> Host.Answer { .init(body: "{\"value\": [\(items.joined(separator: ","))], \"count\": \(items.count)}") }

    private static func get(_ path: String, _ query: String = "", preview: Bool = false) -> String {
        "GET \(root)\(path)?\(query.isEmpty ? "" : "\(query)&")api-version=7.1\(preview ? "-preview" : "")"
    }
    private static let me = "GET /contoso/_apis/connectionData?api-version=7.1-preview"
    private static let meAnswer = Host.Answer(body: #"{"authenticatedUser": {"id": "\#(bob)", "providerDisplayName": "Bob"}}"#)
    private static func evaluations(_ number: Int) -> String {
        "GET /contoso/My%20App/_apis/policy/evaluations?artifactId=vstfs:///CodeReview/CodeReviewId/P/\(number)&api-version=7.1-preview"
    }

    /// Each test has an account of its own, because refusals are shared.
    private func azure(
        _ answers: [String: Host.Answer], account: HostingAccount? = HostingAccount(provider: .azureDevOps, organization: "contoso"),
        source: String = "https://contoso@dev.azure.com/contoso/My%20App/_git/app", base: String = "https://contoso@dev.azure.com/contoso/My%20App/_git/app"
    ) throws -> (provider: AzureDevOpsPullRequests, host: Host) {
        let host = Host(answers), context = try #require(GitHostingService.hostingContext(for: base))
        return (AzureDevOpsPullRequests(
            context: context, source: try #require(GitHostingService.hostingContext(for: source)),
            client: PullRequestClient(host: context.webServer, account: account, token: "secret", send: host.send, provider: .azureDevOps, organization: "contoso"),
            pause: .zero
        ), host)
    }

    private func error(_ work: () async throws -> some Any) async -> (any Error)? {
        do { _ = try await work(); return nil } catch { return error }
    }
    private func body(_ host: Host, _ start: String) -> [String: Any] {
        host.requests.withLock { $0 }.last { "\($0.httpMethod!) \($0.url!.path())".hasPrefix(start) }.map(Host.json) ?? [:]
    }

    // MARK: Reading

    @Test func readsAPullRequestWithItsVotes() async throws {
        let team = Self.person(Self.core, "Core", #", "isContainer": true, "vote": 0, "isRequired": true"#)
        let (azure, host) = try azure([Self.get("/pullRequests/7"): .init(body: Self.pull(
            7, reviewers: "\(Self.person(Self.bob, "Bob", #", "vote": 5"#)), \(Self.person(Self.alice, "Alice", #", "vote": 0"#)), \(team)"
        ))])
        let item = try await azure.get(7)
        #expect(item.number == 7 && item.title == "Fix login" && item.body == "Text" && item.state == .open && item.mergeState == .clean)
        #expect(item.author.login == Self.alice && item.author.shownName == "Alice" && item.author.email == "alice@contoso.example")
        #expect(item.source == .init(name: "feature/login", sha: "aaa", repository: "contoso/My App/app") && item.target.name == "main" && !item.isFromFork)
        #expect(item.labels.map(\.name) == ["bug"] && item.requestedReviewers.map(\.shownName) == ["Alice"] && item.requestedTeams == ["Core"])
        // The team has to approve, whatever others say.
        #expect(item.reviewDecision == .reviewRequired)
        #expect(PullRequestDetail.reviewers(of: item, []).map { "\($0.name) \($0.isTeam) \($0.review.map { "\($0)" } ?? "-")" } == ["Bob false approved", "Alice false -", "Core true -"])
        #expect(item.webURL.absoluteString.hasSuffix("dev.azure.com/contoso/My%20App/_git/app/pullrequest/7"))
        #expect(azure.refspec(item) == "aaa")
        // ":secret", an empty user name.
        #expect(host.requests.withLock { $0 }.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Basic OnNlY3JldA==" && $0.url?.host() == "dev.azure.com" })
    }

    @Test(arguments: [
        (#""isDraft": true"#, PullRequest.State.draft), (#""status": "abandoned", "closedDate": "2026-02-19T00:00:00Z""#, .closed), (#""status": "completed""#, .merged),
        (#""forkSource": {"repository": {"id": "F", "name": "app.bob", "project": {"id": "P2", "name": "Bob"}}}"#, .open),
    ])
    func readsStatesAndForks(changes: String, state: PullRequest.State) async throws {
        let item = try await azure([Self.get("/pullRequests/7"): .init(body: Self.pull(7, changes))]).provider.get(7)
        #expect(item.state == state && item.isFromFork == changes.contains("fork"))
        if item.isFromFork { #expect(item.source.repository == "contoso/Bob/app.bob" && item.allowsEdits) }
    }

    @Test func aListHasTheStateOfItsChecksAndReviews() async throws {
        let (azure, host) = try azure([
            Self.get("/pullrequests", "$skip=0&$top=100&searchCriteria.status=active"): Self.list(
                Self.pull(1, reviewers: Self.person(Self.bob, "Bob", #", "vote": 10"#)), Self.pull(2, reviewers: Self.person(Self.bob, "Bob", #", "vote": -5"#)), Self.pull(3)
            ),
            Self.evaluations(1): Self.list(Self.policy(Self.build, "approved"), Self.policy(Self.approvals, "queued")),
            Self.evaluations(2): Self.list(Self.policy(Self.build, "rejected", isBlocking: false)), Self.me: Self.meAnswer,
        ])
        let all = try await azure.list(state: .open, filter: .all, since: nil)
        #expect(all.map(\.number) == [1, 2, 3] && all.map(\.checks) == [.passing, .failing, nil])
        #expect(all.map(\.reviewDecision) == [.reviewRequired, .changesRequested, .notRequired])
        #expect(try await azure.list(state: .open, filter: .mine, since: nil).isEmpty)
        #expect(host.log.contains("GET /contoso/_apis/connectionData"))
    }

    @Test func closedOnesAreBothKindsByTheirEnd() async throws {
        let time = "$skip=0&$top=100&searchCriteria.minTime=2026-01-01T00:00:00Z&searchCriteria.queryTimeRangeType=closed&searchCriteria.status="
        let (azure, _) = try azure([
            Self.get("/pullrequests", time + "completed"): Self.list(Self.pull(1, #""status": "completed", "closedDate": "2026-02-19T00:00:00Z""#)),
            Self.get("/pullrequests", time + "abandoned"): Self.list(Self.pull(2, #""status": "abandoned", "closedDate": "2026-02-20T00:00:00Z""#)),
        ])
        let all = try await azure.list(state: .closed, filter: .all, since: Date("2026-01-01T00:00:00Z", strategy: .iso8601))
        #expect(all.map(\.number) == [2, 1] && all.map(\.state) == [.closed, .merged])
    }

    @Test func findsThePullRequestOfABranch() async throws {
        let query = "searchCriteria.sourceRefName=refs/heads/feature/login&searchCriteria.status=active&searchCriteria.targetRefName=refs/heads/main"
        let fork = #""forkSource": {"repository": {"id": "F", "name": "app.bob", "project": {"id": "P2", "name": "Bob"}}}"#
        let answers = [Self.get("/pullrequests", query): Self.list(Self.pull(1, fork), Self.pull(2))]
        #expect(try await azure(answers).provider.forBranch("feature/login", into: "main")?.number == 2)
        #expect(try await azure(answers, source: "git@ssh.dev.azure.com:v3/contoso/Bob/app.bob").provider.forBranch("feature/login", into: "main")?.number == 1)
    }

    @Test func checksAreBuildsAndTheNewestStatuses() async throws {
        let (azure, host) = try azure([
            Self.get("/pullRequests/7"): .init(body: Self.pull(7)),
            Self.evaluations(7): Self.list(
                Self.policy(Self.build, "running", #"{"displayName": "CI"}"#, context: #"{"buildId": 12, "buildDefinitionName": "ci.yml"}"#), Self.policy(Self.approvals, "queued")
            ),
            Self.get("/pullRequests/7/statuses"): Self.list(
                #"{"id": 1, "state": "pending", "context": {"name": "size", "genre": "bot"}, "creationDate": "2026-02-18T04:00:00Z"}"#,
                #"{"id": 2, "state": "succeeded", "context": {"name": "size", "genre": "bot"}, "creationDate": "2026-02-18T05:00:00Z", "targetUrl": "https://example.com"}"#
            ),
        ])
        let item = try await azure.get(7), checks = try await azure.checks(of: item)
        #expect(checks.isComplete && checks.checks.map(\.name) == ["CI", "bot/size"] && checks.checks.map(\.state) == [.pending, .passing])
        #expect(checks.checks[0].url?.absoluteString.hasSuffix("/contoso/My%20App/_build/results?buildId=12") == true)
        host.answers.withLock { $0[Self.evaluations(7)] = .init(status: 401) }
        #expect(try await azure.checks(of: item).isComplete == false)
    }

    private static func system(_ id: Int, _ type: String, _ values: String, _ time: String) -> String {
        """
        {"id": \(id), "status": null, "publishedDate": "\(time)", "threadContext": null, "isDeleted": false,
         "properties": {"CodeReviewThreadType": {"$type": "System.String", "$value": "\(type)"}, \(values)},
         "identities": {"1": \(person(bob, "Bob")), "2": \(person(alice, "Alice"))},
         "comments": [{"id": 1, "content": "x", "commentType": "system", "author": \(person(alice, "Service")), "publishedDate": "\(time)"}]}
        """
    }
    private static func talk(_ id: Int, _ status: String, _ text: String, _ place: String = "null") -> String {
        """
        {"id": \(id), "status": \(status), "publishedDate": "2026-02-03T00:00:00Z", "threadContext": \(place), "properties": {}, "identities": null,
         "comments": [{"id": 1, "content": "\(text)", "commentType": "text", "author": \(person(bob, "Bob")), "publishedDate": "2026-02-03T00:00:00Z"},
          {"id": 2, "commentType": "text", "author": \(person(bob, "Bob")), "publishedDate": "2026-02-03T00:00:00Z", "isDeleted": true}]}
        """
    }
    private static let pushes = list(
        #"{"id": 2, "author": \#(person(alice, "Alice")), "createdDate": "2026-02-04T00:00:00Z", "reason": "forcePush", "sourceRefCommit": {"commitId": "c3"}, "commits": [{"commitId": "c3", "comment": "Third", "author": {"name": "Alice"}}, {"commitId": "c1"}]}"#,
        #"{"id": 1, "author": \#(person(alice, "Alice")), "createdDate": "2026-02-01T00:00:00Z", "reason": "create", "sourceRefCommit": {"commitId": "c2"}, "commits": [{"commitId": "c2", "comment": "Second", "author": {"name": "Alice"}}, {"commitId": "c1", "comment": "First", "author": {"name": "Alice"}}]}"#
    )

    @Test func theTimelineComesFromPushesAndSystemThreads() async throws {
        func value(_ name: String, _ value: String) -> String { #""CodeReview\#(name)": {"$type": "x", "$value": \#(value)}"# }
        let (azure, _) = try azure([
            Self.get("/pullRequests/7/iterations", "includeCommits=true"): Self.pushes,
            Self.get("/pullRequests/7/threads"): Self.list(
                Self.system(1, "VoteUpdate", "\(value("VoteResult", #""10""#)), \(value("VotedByIdentity", #""1""#))", "2026-02-02T00:00:00.1234567Z"),
                Self.system(2, "VoteUpdate", "\(value("VoteResult", #""0""#)), \(value("VotedByIdentity", #""1""#))", "2026-02-02T01:00:00Z"),
                Self.system(3, "ReviewersUpdate", [value("ReviewersUpdatedNumAdded", "1"), value("ReviewersUpdatedNumRemoved", "0"), value("ReviewersUpdatedAddedIdentity", #""1""#), value("ReviewersUpdatedByIdentity", #""2""#)].joined(separator: ","), "2026-02-01T12:00:00Z"),
                Self.system(4, "ReviewersUpdate", [value("ReviewersUpdatedNumAdded", "1"), value("ReviewersUpdatedNumRemoved", "0"), value("ReviewersUpdatedAddedIdentity", #""1""#), value("ReviewersUpdatedByIdentity", #""1""#)].joined(separator: ","), "2026-02-01T13:00:00Z"),
                Self.system(5, "RefUpdate", value("RefNewHeadCommit", #""c3""#), "2026-02-04T00:00:00Z"),
                Self.system(6, "StatusUpdate", "\(value("Status", #""Completed""#)), \(value("StatusUpdateAssociatedCommit", #""m""#)), \(value("StatusUpdatedByIdentity", #""2""#))", "2026-02-05T00:00:00Z"),
                Self.talk(7, "null", "From a bot, @<\(Self.bob.uppercased())> and @<dddddddd-0000-0000-0000-000000000004>"), Self.talk(8, #""active""#, "A conversation")
            ),
        ])
        let events = try await azure.timeline(7)
        #expect(events.map(\.kind) == [
            .commit(sha: "c1", message: "First"), .commit(sha: "c2", message: "Second"), .reviewRequest("Bob", isAdded: true), .review(.approved, body: ""),
            .comment(body: "From a bot, @Bob and @someone"), .forcePush(sha: "c3"), .commit(sha: "c3", message: "Third"), .merge(sha: "m"),
        ])
        // The vote was about the first push.
        #expect(events[3].commit == "c2" && events[3].author.login == Self.bob && events[2].author.shownName == "Alice")
        #expect(Set(events.map(\.id)).count == events.count)
    }

    @Test func conversationsAreOnLinesOrOnThePullRequest() async throws {
        let tracked = Self.get("/pullRequests/7/threads", "$baseIteration=0&$iteration=2")
        let right = #"{"filePath": "/src/a.swift", "rightFileStart": {"line": 3, "offset": 1}, "rightFileEnd": {"line": 5, "offset": 2}}"#
        let left = #"{"filePath": "/b.swift", "leftFileStart": {"line": 4, "offset": 1}, "leftFileEnd": {"line": 4, "offset": 2}}"#
        let all = Self.list(Self.talk(1, #""active""#, "Why?", right), Self.talk(2, #""fixed""#, "Old", left), Self.talk(3, #""active""#, "General"), Self.talk(4, "null", "Bot"),
                            Self.system(5, "RefUpdate", #""x": {"$value": "1"}"#, "2026-02-04T00:00:00Z"))
        let (azure, host) = try azure([Self.get("/pullRequests/7/iterations"): Self.pushes, tracked: all])
        let threads = try await azure.reviewThreads(7)
        #expect(threads.map(\.place) == ["src/a.swift:5", "b.swift:4", ""] && threads.map(\.startLine) == [3, nil, nil] && threads.map(\.side) == [.right, .left, .right])
        #expect(threads.map(\.isResolved) == [false, true, false] && threads[0].comments.map(\.id) == ["1/1"])

        host.answers.withLock { ($0[tracked], $0[Self.get("/pullRequests/7/threads")]) = (.init(status: 400), all) }
        #expect(try await azure.reviewThreads(7).count == 3)

        host.answers.withLock {
            $0["POST \(Self.root)/pullRequests/7/threads/1/comments?api-version=7.1"] = .init()
            $0["PATCH \(Self.root)/pullRequests/7/threads/1?api-version=7.1"] = .init()
        }
        try await azure.reply("Because", to: threads[0])
        #expect(body(host, "POST")["content"] as? String == "Because" && body(host, "POST")["parentCommentId"] as? Int == 1)
        try await azure.setResolved(true, threads[0])
        #expect(body(host, "PATCH")["status"] as? Int == 2)
    }

    @Test func workItemsAreShownAndLinked() async throws {
        let items = "GET /contoso/My%20App/_apis/wit/workitems?errorPolicy=omit&fields=System.Title&ids=12,13&api-version=7.1", patch = "PATCH /contoso/My%20App/_apis/wit/workitems/14?api-version=7.1"
        let (azure, host) = try azure([
            Self.get("/pullRequests/7"): .init(body: Self.pull(7)), Self.get("/pullRequests/7/workitems"): Self.list(#"{"id": "12", "url": "x"}"#, #"{"id": "13", "url": "x"}"#),
            items: Self.list(#"{"id": 12, "fields": {"System.Title": "Login fails"}}"#, "null"), patch: .init(),
        ])
        let found = try await azure.issues(7)
        #expect(found.map(\.reference) == ["#12", "#13"] && found.map(\.title) == ["Login fails", ""])
        #expect(found[0].webURL.absoluteString.hasSuffix("/contoso/My%20App/_workitems/edit/12"))
        // A token without work items is still good.
        host.answers.withLock { $0[items] = .init(status: 401) }
        #expect(try await azure.issues(7).map(\.title) == ["", ""])

        let item = try await azure.get(7)
        try await azure.linkIssue(14, to: item)
        let request = try #require(host.requests.withLock { $0.last }), steps = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [[String: Any]])
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json-patch+json" && steps[0]["path"] as? String == "/relations/-")
        #expect((steps[0]["value"] as? [String: Any])?["url"] as? String == "vstfs:///Git/PullRequestId/P%2FR%2F7")
        #expect("\(await error { try await azure.linkIssue(15, to: item) }!)".contains("no work item #15"))
        host.answers.withLock { $0[patch] = .init(status: 401) }
        #expect("\(await error { try await azure.linkIssue(14, to: item) }!)".contains("Work Items (Read & Write)"))
        #expect([" #12", "12"].map(PullRequestIssue.number) == [12, 12] && ["", "#", "-1", "a"].allSatisfy { PullRequestIssue.number($0) == nil })
    }

    @Test func reviewersAreThePeopleAndTeamsOfTheProject() async throws {
        let teams = "GET /contoso/_apis/projects/My%20App/teams"
        let (azure, host) = try azure([
            Self.me: Self.meAnswer, "\(teams)?$top=100&api-version=7.1": Self.list(#"{"id": "\#(Self.core)", "name": "Core"}"#),
            "\(teams)/\(Self.core)/members?$top=100&api-version=7.1": Self.list(#"{"identity": \#(Self.person(Self.bob, "Bob"))}"#, #"{"identity": \#(Self.person(Self.alice, "Alice"))}"#),
            "GET /contoso/My%20App/_apis/wit/tags?api-version=7.1-preview": Self.list(#"{"id": "1", "name": "bug"}"#),
        ])
        let choices = try await azure.choices()
        #expect(choices.reviewers.map(\.shownName) == ["Alice", "Core"] && choices.labels.map(\.name) == ["bug"] && choices.assignees.isEmpty)
        // The token may read code only.
        host.answers.withLock { $0 = [Self.me: Self.meAnswer, "\(teams)?$top=100&api-version=7.1": .init(status: 401), "GET /contoso/My%20App/_apis/wit/tags?api-version=7.1-preview": .init(status: 401)] }
        #expect(try await azure.choices() == PullRequestChoices())
    }

    // MARK: Writing

    @Test func createsAlsoFromAForkAndSetsReviewers() async throws {
        let create = "POST \(Self.root)/pullrequests?api-version=7.1", reviewer = "PUT \(Self.root)/pullRequests/7/reviewers/\(Self.core)?api-version=7.1"
        let (azure, host) = try azure([
            create: .init(status: 201, body: Self.pull(7, reviewers: Self.person(Self.bob, "Bob", #", "vote": 10"#))), Self.get("/pullRequests/7"): .init(body: Self.pull(7)), reviewer: .init(),
            "POST \(Self.root)/pullRequests/7/labels?api-version=7.1": .init(), "DELETE \(Self.root)/pullRequests/7/labels/bug?api-version=7.1": .init(),
        ])
        let new = NewPullRequest(title: "A", body: "B", source: "feature/x", target: "main", isDraft: true)
        let item = try await azure.create(new)
        let sent = body(host, "POST")
        #expect(sent["sourceRefName"] as? String == "refs/heads/feature/x" && sent["isDraft"] as? Bool == true && sent["forkSource"] == nil)
        // Bob keeps the vote.
        _ = try await azure.update(item, PullRequestChange(reviewers: [Self.bob, Self.core], labels: ["new"]))
        let writes = host.log.filter { !$0.hasPrefix("GET") }, item7 = "/pullRequests/7"
        let wanted = ["POST /pullrequests", "POST \(item7)/labels", "DELETE \(item7)/labels/bug", "PUT \(item7)/reviewers/\(Self.core)"]
        #expect(writes == wanted.map { $0.replacingOccurrences(of: " ", with: " \(Self.root)") })
        #expect(body(host, "PUT")["vote"] as? Int == 0)

        let (fork, server) = try self.azure([create: .init(status: 201, body: Self.pull(8)), "GET /contoso/Bob/_apis/git/repositories/app.bob?api-version=7.1": .init(body: #"{"id": "F"}"#)],
                                            source: "https://dev.azure.com/contoso/Bob/_git/app.bob")
        _ = try await fork.create(new)
        #expect(((body(server, "POST")["forkSource"] as? [String: Any])?["repository"] as? [String: Any])?["id"] as? String == "F")
    }

    @Test func aReviewIsAVoteWithConversations() async throws {
        let vote = "PUT \(Self.root)/pullRequests/7/reviewers/\(Self.bob)?api-version=7.1", threads = "POST \(Self.root)/pullRequests/7/threads?api-version=7.1"
        let (azure, host) = try azure([
            Self.me: Self.meAnswer, vote: .init(), threads: .init(), Self.get("/pullRequests/7/iterations"): Self.pushes,
            Self.get("/pullRequests/7/iterations/1/changes", "$compareTo=0&$top=2000"): .init(body: #"{"changeEntries": [{"changeTrackingId": 9, "item": {"path": "/a.swift"}}, {"item": null}]}"#),
        ])
        let comments: [PullRequestReview.LineComment] = [.init(path: "a.swift", body: "One", side: .right, line: 5, startLine: 3), .init(path: "b.swift", body: "Two", side: .left, line: 2)]
        try await azure.submitReview(PullRequestReview(verdict: .requestChanges, body: "", sha: "c2", comments: comments), on: 7)
        #expect(body(host, "PUT")["vote"] as? Int == -5)
        let sent = host.requests.withLock { $0 }.filter { $0.httpMethod == "POST" }.map(Host.json)
        let first = try #require(sent.first), place = first["threadContext"] as? [String: Any], context = first["pullRequestThreadContext"] as? [String: Any]
        let start = place?["rightFileStart"] as? [String: Int], end = place?["rightFileEnd"] as? [String: Int]
        #expect(sent.count == 2 && place?["filePath"] as? String == "/a.swift" && start?["line"] == 3 && end?["line"] == 5)
        // The commit that was reviewed, not the newest.
        let iterations = context?["iterationContext"] as? [String: Int]
        #expect(context?["changeTrackingId"] as? Int == 9 && iterations?["secondComparingIteration"] == 1)
        #expect((sent[1]["threadContext"] as? [String: Any])?["leftFileEnd"] != nil)

        // Words with an approval do not wait for anyone.
        try await azure.submitReview(PullRequestReview(verdict: .approve, body: "Nice", sha: "c2"), on: 7)
        #expect(body(host, "PUT")["vote"] as? Int == 10 && body(host, "POST")["status"] as? Int == 4)

        host.answers.withLock { $0[threads] = .init(status: 403, body: #"{"message": "TF401027: no"}"#) }
        #expect(await error { try await azure.submitReview(PullRequestReview(verdict: .comment, body: "", sha: "c2", comments: comments), on: 7) } is PullRequestError)
    }

    @Test func aReviewTellsWhatWasSentBeforeItBroke() async throws {
        let count = Counter(), (azure, host) = try azure([
            Self.get("/pullRequests/7/iterations"): Self.pushes, Self.get("/pullRequests/7/iterations/1/changes", "$compareTo=0&$top=2000"): .init(body: #"{"changeEntries": []}"#),
            "POST \(Self.root)/pullRequests/7/threads?api-version=7.1": .init(),
        ])
        let broken = AzureDevOpsPullRequests(context: azure.context, source: azure.source, client: PullRequestClient(
            host: "dev.azure.com", account: azure.client.account, token: "", send: { request in
                if request.httpMethod == "POST", count.next() == 2 { throw URLError(.notConnectedToInternet) }
                return try await host.send(request)
            }, provider: .azureDevOps, organization: "contoso"
        ))
        let comments = ["One", "Two"].map { PullRequestReview.LineComment(path: "a", body: $0, side: .right, line: 1) }
        let failure = await error { try await broken.submitReview(PullRequestReview(verdict: .comment, body: "", sha: "c2", comments: comments), on: 7) } as? PartlySentReview
        #expect(failure?.sent == 1 && failure?.reason as? PullRequestError == .offline)
    }

    // MARK: Merging

    private static let bypass = "GET /contoso/_apis/permissions/2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87/32768?tokens=repoV2/P/R/refs/heads/6d00610069006e00&api-version=7.1"

    @Test func policiesSayWhatBlocksAMerge() async throws {
        let (azure, host) = try azure([
            Self.get("/pullRequests/7"): .init(body: Self.pull(7, reviewers: Self.person(Self.bob, "Bob", #", "vote": 10"#))),
            Self.evaluations(7): Self.list(
                Self.policy(Self.approvals, "queued", #"{"minimumApproverCount": 2}"#), Self.policy(Self.build, "rejected", #"{"displayName": "CI"}"#), Self.policy(Self.build, "queued", #"{"displayName": "Docs"}"#),
                Self.policy("c6a1889d-b943-4856-b76f-9e46bb6b0df2", "rejected"), Self.policy("40e92b44-2fe1-4dd6-b3d8-74a9c21d0c6e", "rejected"), Self.policy("unknown", "rejected"),
                Self.policy(Self.build, "rejected", #"{"displayName": "Optional"}"#, isBlocking: false), Self.policy("fa4e907d-c16b-4a4c-9dfa-4916e5d171ab", "approved", #"{"allowSquash": true, "allowRebaseMerge": true}"#)
            ),
            Self.bypass: .init(body: #"{"value": [true]}"#),
        ])
        let options = try await azure.mergeOptions(7)
        #expect(options.methods == [.squash, .rebaseMerge] && options.state == .blocked && options.head == "aaa")
        #expect(options.canBypass && options.canAutoMerge && options.deletesWithMerge)
        #expect(options.texts[.squash] == .init(title: "Merged PR 7: Fix login", message: "Text"))
        let detail = PullRequestDetail(
            pullRequest: try await azure.get(7), items: [], reviewers: [], checks: nil, checksNotice: nil, access: nil, issues: [], hasAccount: true, reviewed: nil, loaded: .now
        )
        let blockers = options.blockers(detail, sha: "aaa")
        #expect(blockers.map(\.text) == [
            "Needs 1 more approval.", "Not all comments are resolved.", "No work item is linked.", "Not met: Some rule", "Failed: CI", "Not finished: Docs",
        ])
        #expect(blockers.allSatisfy { $0.isRule })

        host.answers.withLock { $0[Self.evaluations(7)] = Self.list() }
        let free = try await azure.mergeOptions(7)
        #expect(free.methods == [.merge, .squash, .rebase, .rebaseMerge] && free.state == .clean && !free.canBypass && free.blockers(detail, sha: "aaa").isEmpty)
    }

    @Test func aMergeWaitsForItsEnd() async throws {
        let patch = "PATCH \(Self.root)/pullRequests/7?api-version=7.1", get = Self.get("/pullRequests/7")
        let (azure, host) = try azure([patch: .init(body: Self.pull(7)), get: .init(body: Self.pull(7, #""status": "completed""#))])
        try await azure.merge(7, PullRequestMerge(method: .rebaseMerge, sha: "aaa", title: "T", message: "M", deletesBranch: true, skipsRules: true))
        let sent = body(host, "PATCH"), options = try #require(sent["completionOptions"] as? [String: Any])
        let source = sent["lastMergeSourceCommit"] as? [String: Any]
        #expect(sent["status"] as? String == "completed" && source?["commitId"] as? String == "aaa")
        #expect(options["mergeStrategy"] as? String == "rebaseMerge" && options["mergeCommitMessage"] as? String == "T\n\nM")
        #expect(options["deleteSourceBranch"] as? Bool == true && options["bypassPolicy"] as? Bool == true)

        let merge = PullRequestMerge(method: .merge, sha: "aaa")
        host.answers.withLock { $0[get] = .init(body: Self.pull(7, #""mergeStatus": "failure", "mergeFailureMessage": "No""#)) }
        #expect(await error { try await azure.merge(7, merge) } as? PullRequestError == .validation(message: "No"))
        host.answers.withLock { $0[get] = .init(body: Self.pull(7, #""mergeStatus": "queued""#)) }
        #expect(await error { try await azure.merge(7, merge) } as? PullRequestError == .unconfirmed)
        // A new commit is told apart from other conflicts.
        host.answers.withLock { $0[patch] = .init(status: 409, body: #"{"message": "Stale", "typeKey": "GitPullRequestStaleException"}"#) }
        #expect(await error { try await azure.merge(7, merge) } as? PullRequestError == .conflict(message: "Stale"))
        host.answers.withLock { $0[patch] = .init(status: 409, body: #"{"message": "There", "typeKey": "GitPullRequestExistsException"}"#) }
        #expect(await error { try await azure.merge(7, merge) } as? PullRequestError == .validation(message: "There"))
    }

    @Test func autoCompleteIsSetForMeAndTakenBack() async throws {
        let patch = "PATCH \(Self.root)/pullRequests/7?api-version=7.1", nobody = "00000000-0000-0000-0000-000000000000"
        let (azure, host) = try azure([patch: .init(), Self.me: Self.meAnswer, Self.get("/pullRequests/7"): .init(body: Self.pull(7, #""autoCompleteSetBy": \#(Self.person(Self.bob, "Bob"))"#))])
        let item = try await azure.get(7)
        #expect(item.isAutoMergeOn)
        try await azure.setAutoMerge(PullRequestMerge(method: .squash, sha: "aaa", deletesBranch: true), on: item)
        #expect((body(host, "PATCH")["autoCompleteSetBy"] as? [String: Any])?["id"] as? String == Self.bob)
        try await azure.setAutoMerge(nil, on: item)
        #expect((body(host, "PATCH")["autoCompleteSetBy"] as? [String: Any])?["id"] as? String == nobody)
        guard case .conflict = await error({ try await azure.setAutoMerge(PullRequestMerge(method: .squash, sha: "old"), on: item) }) as? PullRequestError else { Issue.record("merged what nobody saw"); return }
    }

    // MARK: Errors, addresses

    @Test func aRefusedTokenIsNotAMissingPermission() async throws {
        let account = HostingAccount(provider: .azureDevOps, organization: "contoso"), path = Self.get("/pullRequests/7")
        for status in [203, 302, 401] {
            let failure = await error { try await azure([path: .init(status: status, body: "<html>")], account: account).provider.get(7) } as? AccountSignInError
            #expect(failure?.reason == .rejected, "\(status)")
        }
        #expect(AccountSignIn.isRefused(account, at: ["https://dev.azure.com/contoso"]))
        let none = await error { try await azure([path: .init(status: 302)], account: nil).provider.get(7) } as? AccountSignInError
        #expect(none?.reason == .noAccount && none?.account?.organization == "contoso" && none?.account?.host == "dev.azure.com")
        #expect(await error { try await azure([path: .init(status: 403, body: #"{"message": "TF401027"}"#)]).provider.get(7) } as? PullRequestError == .missingPermission("", message: "TF401027"))
        #expect(await error { try await azure([:]).provider.get(7) } as? PullRequestError == .notFound)
    }

    @Test(arguments: [
        ("https://dev.azure.com/contoso/My%20App/_git/app", "contoso/My App/app"), ("git@ssh.dev.azure.com:v3/contoso/My%20App/app", "contoso/My App/app"),
        ("https://contoso.visualstudio.com/DefaultCollection/My%20App/_git/app", "contoso/My App/app"), ("https://dev.azure.com/contoso/_git/app", "contoso/app/app"),
        ("https://contoso.visualstudio.com/_git/app", "contoso/app/app"),
    ])
    func everyAddressHasItsProject(url: String, name: String) async throws {
        let remotes = [Remote(name: "origin", url: url)], context = try #require(PullRequests.context(for: nil, remotes: remotes))
        #expect(context.fullName == name && context.azureProjectURL.hasSuffix(name.contains("My App") ? "/My%20App" : "/app"))
        let host = Host([:]), provider = try #require(try await PullRequests.provider(
            for: nil, remotes: remotes, allowsPrompts: false, in: URL(fileURLWithPath: "/tmp"), signIn: nil, send: host.send
        ))
        _ = await error { try await provider.get(7) }
        let asked = host.requests.withLock { $0.first?.url?.absoluteString }, project = name.contains("My App") ? "My%20App" : "app"
        #expect(asked == "https://dev.azure.com/contoso/\(project)/_apis/git/repositories/app/pullRequests/7?api-version=7.1")
        #expect(context.newAccount.organization == "contoso" && context.newAccount.host == "dev.azure.com")
    }

    @Test(arguments: [
        ("https://contoso@dev.azure.com/contoso/My%20App/_git/app", "https://dev.azure.com/contoso/Bob%20B/_git/app.bob"),
        ("git@ssh.dev.azure.com:v3/contoso/My%20App/app", "git@ssh.dev.azure.com:v3/contoso/Bob%20B/app.bob"),
        ("https://contoso.visualstudio.com/My%20App/_git/app", "https://contoso.visualstudio.com/Bob%20B/_git/app.bob"),
    ])
    func aForkHasTheSameKindOfAddress(base: String, fork: String) {
        #expect(PullRequestCheckout.forkURL("contoso/Bob B/app.bob", like: Remote(name: "origin", url: base)) == fork)
    }

    @Test func numbersLinkToWorkItemsAndPullRequests() throws {
        let context = try #require(GitHostingService.hostingContext(for: "https://dev.azure.com/contoso/App/_git/app"))
        let links = Markdown.links(for: context, own: [])
        #expect(links.map(\.name) == ["work item", "pull request", "commit"])
        #expect(links[0].urlTemplate == "https://dev.azure.com/contoso/App/_workitems/edit/$1" && links[1].urlTemplate == "https://dev.azure.com/contoso/App/_git/app/pullrequest/$1")
    }

    @Test func aLongDescriptionIsCutWhereTheHostWouldRefuseIt() {
        let text = PullRequestDraft.text(branch: "a", commits: [], message: Array(repeating: "line", count: 2000).joined(separator: "\n"), template: "Template", limit: 4000)
        #expect(text.body.utf16.count <= 4000 && text.body.utf16.count > 3900 && text.body.hasPrefix("Template") && text.body.hasSuffix("line\n…"))
    }
}

private final class Counter: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)
    func next() -> Int { value.withLock { $0 += 1; return $0 } }
}
