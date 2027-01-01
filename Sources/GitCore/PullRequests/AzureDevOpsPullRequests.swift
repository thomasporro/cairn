import Foundation

/// Pull requests of Azure DevOps Services. What it knows of a pull request is in several places: votes are with the reviewers,
/// the history is in threads the system writes, and the rules are policies.
struct AzureDevOpsPullRequests: PullRequestProvider {
    let context: GitHostingContext
    /// The repository with the source branches: a fork, or the same as `context`.
    let source: GitHostingContext
    let client: PullRequestClient
    /// Between two looks at a merge that runs.
    var pause = Duration.seconds(1)

    var hasAccount: Bool { client.account != nil }

    private static func path(_ name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? name
    }
    private static func project(_ context: GitHostingContext) -> String { "/\(path(context.project ?? ""))/_apis" }
    private static func root(_ context: GitHostingContext) -> String { "\(project(context))/git/repositories/\(path(context.repository ?? ""))" }
    private var project: String { Self.project(context) }
    private var root: String { Self.root(context) }
    private func pull(_ number: Int) -> String { "\(root)/pullRequests/\(number)" }

    // MARK: Read

    func list(state: PullRequestListState?, filter: PullRequestFilter, since: Date?) async throws -> [PullRequest] {
        let me = filter.needsLogin ? try await login() : nil
        var found: [PullRequest] = []
        for status in [state != .closed ? "active" : nil, state != .open ? "completed" : nil, state != .open ? "abandoned" : nil].compactMap(\.self) {
            var query = ["searchCriteria.status": status]
            if let since, status != "active" {
                query["searchCriteria.minTime"] = since.formatted(.iso8601)
                query["searchCriteria.queryTimeRangeType"] = "closed"
            }
            found += try await client.list("\(root)/pullrequests", query) { (page: List<Pull>) in page.value.map { $0.model(context) } }
        }
        found = found.filter { filter.includes($0, login: me) && $0.updated >= since ?? .distantPast }.sorted { $0.updated > $1.updated }
        return await withPolicies(Array(found.prefix(500)))
    }

    /// shortcut: the 20 newest open ones, because each needs a request of its own. Ask for more when someone misses the icons.
    private func withPolicies(_ list: [PullRequest]) async -> [PullRequest] {
        guard hasAccount else { return list }
        let open = list.filter { $0.state == .open || $0.state == .draft }.prefix(20)
        let all = await withTaskGroup(of: (Int, [Policy]?).self) { group in
            for item in open { group.addTask { (item.number, try? await policies(item)) } }
            return await group.reduce(into: [Int: [Policy]]()) { $0[$1.0] = $1.1 }
        }
        return list.map { item in
            guard let policies = all[item.number] else { return item }
            var item = item
            item.checks = PullRequestChecks(checks: policies.compactMap { $0.check(context) }, isComplete: true).state
            if item.reviewDecision != .changesRequested, policies.contains(where: { $0.isUnmet && $0.isAboutReviewers }) { item.reviewDecision = .reviewRequired }
            return item
        }
    }

    private func policies(_ item: PullRequest) async throws -> [Policy] {
        let id = "vstfs:///CodeReview/CodeReviewId/\(item.azureProject)/\(item.number)"
        return (try await client.get("\(project)/policy/evaluations", ["artifactId": id]) as List<Policy>).value.filter { $0.configuration.isEnabled != false }
    }

    private func me() async throws -> Identity {
        struct Answer: Decodable { let authenticatedUser: Identity }
        try client.requireAccount()
        return (try await client.get("/_apis/connectionData") as Answer).authenticatedUser
    }

    func login() async throws -> String { try await me().id }

    func get(_ number: Int) async throws -> PullRequest { (try await client.get(pull(number)) as Pull).model(context) }

    func forBranch(_ branch: String, into target: String) async throws -> PullRequest? {
        let found: List<Pull> = try await client.get("\(root)/pullrequests", [
            "searchCriteria.status": "active", "searchCriteria.sourceRefName": "refs/heads/\(branch)", "searchCriteria.targetRefName": "refs/heads/\(target)",
        ])
        return found.value.map { $0.model(context) }.first {
            $0.source.name == branch && $0.target.name == target && $0.source.repository?.lowercased() == source.fullName?.lowercased()
        }
    }

    func choices() async throws -> PullRequestChoices {
        struct Team: Decodable { let id: String, name: String }
        struct Member: Decodable { let identity: Identity }
        struct Tag: Decodable { let name: String }
        // The token may lack the permission for either.
        func all<Item: Decodable & Sendable>(_ path: String) async throws -> [Item] {
            do {
                let answer: List<Item> = try await client.get(path, path.contains("/teams") ? ["$top": "100"] : [:])
                return answer.value
            } catch PullRequestError.missingPermission { return [] }
        }
        let teamsPath = "/_apis/projects/\(Self.path(context.project ?? ""))/teams"
        async let tags: [Tag] = all("\(project)/wit/tags")
        async let me = login()
        let teams: [Team] = try await all(teamsPath)
        // shortcut: 20 teams of 100 people, search the organization when a project has more.
        let people = try await withThrowingTaskGroup(of: [Member].self) { group in
            for team in teams.prefix(20) { group.addTask { try await all("\(teamsPath)/\(team.id)/members") } }
            return try await group.reduce(into: [String: PullRequest.User]()) { found, page in
                for member in page where member.identity.isContainer != true { found[member.identity.id] = member.identity.model }
            }
        }
        var choices = PullRequestChoices(), users = people
        users[try await me] = nil
        choices.reviewers = (users.values + teams.map { .init(login: $0.id, name: $0.name) }).sorted {
            $0.shownName.localizedStandardCompare($1.shownName) == .orderedAscending
        }
        choices.labels = try await tags.map { .init(name: $0.name, color: "") }
        return choices
    }

    func checks(of pullRequest: PullRequest) async throws -> PullRequestChecks {
        var checks: [PullRequestCheck] = [], isComplete = true
        do { checks = try await policies(pullRequest).compactMap { $0.check(context) } } catch PullRequestError.missingPermission { isComplete = false }
        // Every new state of a status is one more entry.
        var seen = Set(checks.map(\.name))
        for status in (try await client.get("\(pull(pullRequest.number))/statuses") as List<Status>).value.sorted(by: { $0.date > $1.date })
        where seen.insert(status.context.title).inserted { checks.append(status.check) }
        return PullRequestChecks(checks: checks, isComplete: isComplete)
    }

    private func threads(_ number: Int, tracked iteration: Int? = nil) async throws -> [Thread] {
        let all: List<Thread> = try await client.get("\(pull(number))/threads", iteration.map { ["$iteration": "\($0)", "$baseIteration": "0"] } ?? [:])
        return all.value.filter { $0.isDeleted != true }
    }

    private func iterations(_ number: Int, commits: Bool = false) async throws -> [Iteration] {
        (try await client.get("\(pull(number))/iterations", commits ? ["includeCommits": "true"] : [:]) as List<Iteration>).value.sorted { $0.id < $1.id }
    }

    func timeline(_ number: Int) async throws -> [PullRequestEvent] {
        async let pushes = iterations(number, commits: true)
        let threads = try await threads(number), iterations = try await pushes
        var events: [PullRequestEvent] = [], known = Set<String>()
        for push in iterations {
            let sha = push.sourceRefCommit?.commitId
            if push.reason == "forcePush" || push.reason == "rebase" {
                events.append(.init(id: "push \(push.id)", kind: .forcePush(sha: sha), author: push.author.model, date: push.createdDate, webURL: nil))
            }
            // The newest comes first, and an iteration can have the commits of those before it.
            for commit in (push.commits ?? []).reversed() where known.insert(commit.commitId).inserted {
                events.append(.init(
                    id: commit.commitId, kind: .commit(sha: commit.commitId, message: commit.comment ?? ""),
                    author: .init(login: commit.author?.name ?? ""), date: push.createdDate, webURL: nil
                ))
            }
        }
        let names = Self.names(threads)
        for thread in threads {
            guard let kind = thread.kind else {
                // Those with a status are conversations, see `reviewThreads`.
                if thread.threadContext?.filePath == nil, thread.status == nil {
                    events += thread.written.map {
                        .init(id: "\(thread.id)/\($0.id)", kind: .comment(body: Self.named($0.content ?? "", names)), author: $0.author.model, date: $0.publishedDate, webURL: page(number, thread))
                    }
                }
                continue
            }
            var event = PullRequestEvent(id: "thread \(thread.id)", kind: kind, author: thread.actor, date: thread.publishedDate, webURL: nil)
            // What was there when the vote was given.
            if case .review = kind { event.commit = iterations.last { $0.createdDate <= thread.publishedDate }?.sourceRefCommit?.commitId }
            events.append(event)
        }
        // Stable, so that the commits of one push stay in order.
        return events.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
    }

    func access(_ number: Int) async throws -> PullRequestAccess? {
        // Everyone else gets Azure's own message when they try.
        PullRequestAccess(login: try await login(), canEdit: true, canClose: true, canReopen: true, canReviewOwn: true)
    }

    func issues(_ number: Int) async throws -> [PullRequestIssue] {
        struct Reference: Decodable { let id: String }
        struct WorkItem: Decodable {
            struct Fields: Decodable {
                let title: String?
                enum CodingKeys: String, CodingKey { case title = "System.Title" }
            }
            let id: Int, fields: Fields
        }
        let ids = (try await client.get("\(pull(number))/workitems") as List<Reference>).value.compactMap { Int($0.id) }
        guard !ids.isEmpty else { return [] }
        let query = ["ids": ids.prefix(200).map(String.init).joined(separator: ","), "fields": "System.Title", "errorPolicy": "omit"]
        var titles: [Int: String] = [:]
        do {
            let items: List<WorkItem?> = try await client.get("\(project)/wit/workitems", query)
            for case let item? in items.value { titles[item.id] = item.fields.title }
        } catch is PullRequestError {} // The numbers are worth showing too.
        return ids.compactMap { id in
            URL(string: "\(context.azureProjectURL)/_workitems/edit/\(id)").map { PullRequestIssue(title: titles[id] ?? "", reference: "#\(id)", webURL: $0) }
        }
    }

    func reviewThreads(_ number: Int) async throws -> [PullRequestThread] {
        let last = try await iterations(number).last?.id
        let all: [Thread]
        // With the lines where they are now. Without an answer to that, where they were.
        do { all = try await threads(number, tracked: last) } catch PullRequestError.validation { all = try await threads(number) }
        let names = Self.names(all)
        return all.compactMap { thread in
            let place = thread.threadContext, path = place?.filePath, comments = thread.written
            guard thread.kind == nil, !comments.isEmpty, path != nil || thread.status != nil else { return nil }
            let isLeft = place?.rightFileEnd == nil && place?.leftFileEnd != nil
            let end = isLeft ? place?.leftFileEnd : place?.rightFileEnd, start = isLeft ? place?.leftFileStart : place?.rightFileStart
            return PullRequestThread(
                id: "\(thread.id)", path: path.map { String($0.drop { $0 == "/" }) } ?? "", side: isLeft ? .left : .right,
                line: end?.line, startLine: start?.line == end?.line ? nil : start?.line, originalLine: nil, diffHunk: "",
                isResolved: !["active", "pending", nil].contains(thread.status), isOutdated: false,
                comments: comments.map {
                    .init(id: "\(thread.id)/\($0.id)", body: Self.named($0.content ?? "", names), author: $0.author.model, created: $0.publishedDate, webURL: page(number, thread))
                }
            )
        }
    }

    private func page(_ number: Int, _ thread: Thread) -> URL? { URL(string: "\(context.webURL.absoluteString)/pullrequest/\(number)?discussionId=\(thread.id)") }

    private static func names(_ threads: [Thread]) -> [String: String] {
        let people = threads.flatMap { $0.comments.map(\.author) + ($0.identities ?? [:]).values }
        return Dictionary(people.map { ($0.id.lowercased(), $0.model.shownName) }) { first, _ in first }
    }

    /// Azure DevOps keeps a mention as `@<id>`.
    static func named(_ text: String, _ names: [String: String]) -> String {
        text.replacing(/@<([0-9A-Fa-f-]{36})>/) { "@\(names[$0.1.lowercased()] ?? "someone")" }
    }

    /// There is only a ref for the test merge, but the server gives out any commit it has, also of a fork or a deleted branch.
    func refspec(_ pullRequest: PullRequest) -> String? { pullRequest.source.sha.isEmpty ? nil : pullRequest.source.sha }

    // MARK: Write

    func create(_ new: NewPullRequest) async throws -> PullRequest {
        struct Repository: Decodable { let id: String }
        var body: [String: any Sendable] = [
            "title": new.title, "description": new.body, "isDraft": new.isDraft,
            "sourceRefName": "refs/heads/\(new.source)", "targetRefName": "refs/heads/\(new.target)",
        ]
        if source.fullName?.lowercased() != context.fullName?.lowercased() {
            body["forkSource"] = ["repository": ["id": (try await client.get(Self.root(source)) as Repository).id]]
        }
        return try client.decode(await client.write("POST", "\(root)/pullrequests", body), as: Pull.self).model(context)
    }

    func update(_ pullRequest: PullRequest, _ change: PullRequestChange) async throws -> PullRequest {
        let path = pull(pullRequest.number)
        var fields: [String: any Sendable] = [:]
        fields["title"] = change.title
        fields["description"] = change.body
        fields["isDraft"] = change.isDraft
        if !fields.isEmpty { try await client.write("PATCH", path, fields) }
        func name(_ text: String) -> String { text.lowercased() }
        if let wanted = change.labels {
            let now = pullRequest.labels.map(\.name)
            for label in wanted where !now.map(name).contains(name(label)) { try await client.write("POST", "\(path)/labels", ["name": label]) }
            for label in now where !wanted.map(name).contains(name(label)) { try await client.write("DELETE", "\(path)/labels/\(Self.path(label))", [String: String]()) }
        }
        if let wanted = change.reviewers {
            // Not those who are there already: it would take their vote away.
            let all = (pullRequest.reviewers ?? []).map { name($0.user.login) }
            for id in wanted where !all.contains(name(id)) { try await client.write("PUT", "\(path)/reviewers/\(id)", ["id": id, "vote": 0]) }
            for user in pullRequest.requestedReviewers where !wanted.map(name).contains(name(user.login)) {
                try await client.write("DELETE", "\(path)/reviewers/\(user.login)", [String: String]())
            }
        }
        return try await get(pullRequest.number)
    }

    func close(_ number: Int) async throws { try await client.write("PATCH", pull(number), ["status": "abandoned"]) }
    func reopen(_ number: Int) async throws { try await client.write("PATCH", pull(number), ["status": "active"]) }

    /// The vote goes first: when it is refused, nothing was sent, and sending it again changes nothing.
    func submitReview(_ review: PullRequestReview, on number: Int) async throws {
        if review.verdict != .comment {
            let id = try await login()
            // "Approved" and "Waiting for the author". "Rejected" is more than asking for changes.
            try await client.write("PUT", "\(pull(number))/reviewers/\(id)", ["id": id, "vote": review.verdict == .approve ? 10 : -5])
        }
        var sent = 0
        do {
            if !review.comments.isEmpty {
                let all = try await iterations(number)
                // `last` is the newest, so a review of an older commit keeps its own lines.
                guard let iteration = all.last(where: { $0.sourceRefCommit?.commitId == review.sha }) ?? all.last else { throw PullRequestError.notFound }
                let changes: Changes = try await client.get("\(pull(number))/iterations/\(iteration.id)/changes", ["$top": "2000", "$compareTo": "0"])
                let tracking = Dictionary(changes.changeEntries.compactMap { entry in entry.item?.path.map { ($0, entry.changeTrackingId) } }) { first, _ in first }
                for comment in review.comments {
                    try await client.write("POST", "\(pull(number))/threads", Self.thread(comment, iteration: iteration.id, tracking: tracking["/\(comment.path)"] ?? nil))
                    sent += 1
                }
            }
            if !review.body.isEmpty {
                // An approval with words should not wait for someone to resolve them.
                try await client.write("POST", "\(pull(number))/threads", Self.thread(review.body, status: review.verdict == .approve ? 4 : 1))
            }
        } catch {
            if sent == 0 { throw error }
            throw PartlySentReview(sent: sent, reason: error)
        }
    }

    /// `status`: 1 active, 2 fixed, 4 closed.
    private static func thread(_ body: String, status: Int = 1) -> [String: any Sendable] {
        ["comments": [["parentCommentId": 0, "content": body, "commentType": 1] as [String: any Sendable]], "status": status]
    }

    private static func thread(_ comment: PullRequestReview.LineComment, iteration: Int, tracking: Int?) -> [String: any Sendable] {
        var body = thread(comment.body)
        let side = comment.side == .left ? "left" : "right"
        func position(_ line: Int) -> [String: Int] { ["line": line, "offset": 1] }
        body["threadContext"] = [
            "filePath": "/\(comment.path)", "\(side)FileStart": position(comment.startLine ?? comment.line), "\(side)FileEnd": position(comment.line),
        ] as [String: any Sendable]
        // The same one twice stands for the whole pull request.
        var place: [String: any Sendable] = ["iterationContext": ["firstComparingIteration": iteration, "secondComparingIteration": iteration]]
        place["changeTrackingId"] = tracking
        body["pullRequestThreadContext"] = place
        return body
    }

    /// Active, as in the browser, so that it can be resolved.
    func addComment(_ body: String, on number: Int) async throws { try await client.write("POST", "\(pull(number))/threads", Self.thread(body)) }

    /// A comment's id is `thread/comment`, and a thread does not know its pull request.
    private func path(_ thread: PullRequestThread) throws -> String {
        guard let link = thread.comments.first?.webURL, let number = Int(link.lastPathComponent) else { throw PullRequestError.notFound }
        return "\(pull(number))/threads/\(thread.id)"
    }

    func reply(_ body: String, to thread: PullRequestThread) async throws {
        let first = thread.comments.first?.id.split(separator: "/").last.flatMap { Int($0) } ?? 1
        try await client.write("POST", "\(path(thread))/comments", ["content": body, "parentCommentId": first, "commentType": 1])
    }

    func setResolved(_ isResolved: Bool, _ thread: PullRequestThread) async throws {
        try await client.write("PATCH", path(thread), ["status": isResolved ? 2 : 1])
    }

    /// Azure DevOps has such a mark only for its own page.
    func setViewed(_ isViewed: Bool, _ path: String, on pullRequest: PullRequest) async throws {}

    func linkIssue(_ id: Int, to pullRequest: PullRequest) async throws {
        let link: [String: any Sendable] = [
            "rel": "ArtifactLink", "url": "vstfs:///Git/PullRequestId/\(pullRequest.hostID)", "attributes": ["name": "Pull Request"],
        ]
        do {
            try await client.patch("\(project)/wit/workitems/\(id)", [["op": "add", "path": "/relations/-", "value": link]])
        } catch PullRequestError.notFound {
            throw PullRequestError.validation(message: "There is no work item #\(id) in \(context.project ?? "this project"), or this account can’t see it.")
        } catch PullRequestError.missingPermission(_, let message) {
            throw PullRequestError.missingPermission("Work Items (Read & Write)", message: message)
        }
    }

    // MARK: Merge

    func mergeOptions(_ number: Int) async throws -> PullRequestMergeOptions {
        let pull: Pull = try await client.get(pull(number)), item = pull.model(context)
        let policies = try await policies(item), unmet = Self.unmet(policies, item, pull)
        let allowed = policies.first { $0.kind == .mergeStrategy && $0.configuration.isBlocking != false }?.configuration.settings
        let methods: [(PullRequestMergeMethod, Bool?)] = [
            (.merge, allowed?.allowNoFastForward), (.squash, allowed?.allowSquash ?? allowed?.useSquashMerge), (.rebase, allowed?.allowRebase), (.rebaseMerge, allowed?.allowRebaseMerge),
        ]
        let text = PullRequestMergeText(title: "Merged PR \(number): \(item.title)", message: item.body)
        return PullRequestMergeOptions(
            methods: methods.filter { allowed == nil || $0.1 == true }.map(\.0), preferred: nil, deletesBranch: false,
            state: item.mergeState == .clean && !unmet.isEmpty ? .blocked : item.mergeState, canBypass: unmet.isEmpty ? false : try await mayBypass(pull),
            head: item.source.sha, canAutoMerge: true, reviewDecision: item.reviewDecision,
            texts: Dictionary(uniqueKeysWithValues: methods.map { ($0.0, text) }), unmet: unmet, deletesWithMerge: true
        )
    }

    private static func unmet(_ policies: [Policy], _ item: PullRequest, _ pull: Pull) -> [PullRequestBlocker] {
        var found: [PullRequestBlocker] = []
        func add(_ kind: PullRequestBlocker.Kind, _ text: String) { found.append(.init(kind: kind, text: text)) }
        if let message = pull.mergeFailureMessage, !message.isEmpty, item.mergeState == .blocked { add(.rule, message) }
        let unmet = policies.filter(\.isUnmet)
        if item.reviewDecision == .changesRequested, unmet.contains(where: \.isAboutReviewers) { add(.changesRequested, "A reviewer requested changes.") }
        for policy in unmet {
            switch policy.kind {
            case .approvals:
                let left = (policy.configuration.settings?.minimumApproverCount ?? 1) - (item.reviewers ?? []).count { !$0.isTeam && $0.review == .approved }
                add(.approvals, left > 0 ? "Needs \(left) more \(left == 1 ? "approval" : "approvals")." : "Needs an approval from someone else.")
            case .reviewers: add(.approvals, "Needs an approval from a required reviewer.")
            case .comments: add(.conversations, "Not all comments are resolved.")
            case .workItems: add(.rule, "No work item is linked.")
            case .build, .status, .mergeStrategy: break
            case nil: add(.rule, "Not met: \(policy.name)")
            }
        }
        let checks = unmet.filter(\.isCheck)
        let failing = checks.filter { $0.state == .failing }.map(\.name), pending = checks.filter { $0.state != .failing }.map(\.name)
        if !failing.isEmpty { add(.failingChecks, "Failed: \(PullRequestMergeOptions.list(failing))") }
        if !pending.isEmpty { add(.pendingChecks, "Not finished: \(PullRequestMergeOptions.list(pending))") }
        return found
    }

    /// "Bypass policies when completing pull requests" on the target branch. False when Azure DevOps does not tell.
    private func mayBypass(_ pull: Pull) async throws -> Bool {
        struct Answer: Decodable { let value: [Bool] }
        // The names of branches are written as the hexadecimal digits of UTF-16.
        let branch = pull.targetRefName.branchName.split(separator: "/").map { part in
            part.utf16.map { String(format: "%02x%02x", $0 & 0xFF, $0 >> 8) }.joined()
        }.joined(separator: "/")
        let token = "repoV2/\(pull.repository.project.id)/\(pull.repository.id)/refs/heads/\(branch)"
        do {
            let answer: Answer = try await client.get("/_apis/permissions/2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87/32768", ["tokens": token])
            return answer.value.first == true
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return false
        }
    }

    private static func completion(_ merge: PullRequestMerge) -> [String: any Sendable] {
        let strategy = switch merge.method {
        case .merge: "noFastForward"
        case .squash: "squash"
        case .rebase: "rebase"
        case .rebaseMerge: "rebaseMerge"
        }
        var options: [String: any Sendable] = ["mergeStrategy": strategy, "deleteSourceBranch": merge.deletesBranch, "bypassPolicy": merge.skipsRules]
        if let title = merge.title { options["mergeCommitMessage"] = [title, merge.message ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n") }
        if merge.skipsRules { options["bypassReason"] = "Merged in Cairn without waiting for requirements" }
        return options
    }

    /// The server merges after it has answered, so this waits for the end.
    func merge(_ number: Int, _ merge: PullRequestMerge) async throws {
        try await client.write("PATCH", pull(number), [
            "status": "completed", "lastMergeSourceCommit": ["commitId": merge.sha], "completionOptions": Self.completion(merge),
        ])
        for _ in 0..<30 {
            let now: Pull
            do { now = try await client.get(pull(number)) } catch PullRequestError.offline { throw PullRequestError.unconfirmed }
            if now.status == "completed" { return }
            switch now.mergeStatus {
            case "conflicts": throw PullRequestError.validation(message: "It has conflicts with \(now.targetRefName.branchName).")
            case "failure", "rejectedByPolicy":
                throw PullRequestError.validation(message: now.mergeFailureMessage ?? "Azure DevOps could not merge it. A rule of \(now.targetRefName.branchName) may not allow it.")
            default: try await Task.sleep(for: pause)
            }
        }
        throw PullRequestError.unconfirmed
    }

    func setAutoMerge(_ merge: PullRequestMerge?, on pullRequest: PullRequest) async throws {
        guard let merge else { return try await setAutoComplete(["autoCompleteSetBy": ["id": Identity.nobody]], pullRequest) }
        // It has no way to name the commit, so a push in between would be merged without a look.
        guard try await get(pullRequest.number).source.sha == merge.sha else { throw PullRequestError.conflict(message: "New commits were pushed, review them first.") }
        try await setAutoComplete(["autoCompleteSetBy": ["id": try await login()], "completionOptions": Self.completion(merge)], pullRequest)
    }

    private func setAutoComplete(_ body: [String: any Sendable], _ pullRequest: PullRequest) async throws {
        try await client.write("PATCH", pull(pullRequest.number), body)
    }

    // Azure DevOps never asks for the newest target (`canUpdateBranch`) and deletes the branch itself (`deletesWithMerge`).
    func updateBranch(_ pullRequest: PullRequest) async throws { throw PullRequestError.notFound }
    func deleteBranch(_ name: String) async throws { throw PullRequestError.notFound }
}

extension GitHostingContext {
    /// The page of the project, where its work items and builds are.
    var azureProjectURL: String {
        let all = webURL.absoluteString, project = (project ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        let start = all.range(of: "/_git/").map { String(all[..<$0.lowerBound]) } ?? all
        // The address can leave out a project that is named as the repository.
        return start.hasSuffix("/\(project)") ? start : "\(start)/\(project)"
    }
}

private extension PullRequest {
    /// `hostID` is `project%2Frepository%2Fnumber`, as links to a pull request have it.
    var azureProject: String { hostID.components(separatedBy: "%2F").first ?? "" }
}

private extension String {
    /// Without `refs/heads/`.
    var branchName: String { hasPrefix("refs/heads/") ? String(dropFirst(11)) : self }
}

// MARK: - Answers

private struct List<Item: Decodable>: Decodable { let value: [Item] }
extension List: Sendable where Item: Sendable {}

private struct Identity: Decodable, Sendable {
    static let nobody = "00000000-0000-0000-0000-000000000000"
    let id: String, displayName: String?, providerDisplayName: String?, uniqueName: String?, isContainer: Bool?
    var model: PullRequest.User {
        // A service has no email, and a team a path.
        .init(login: id, name: displayName ?? providerDisplayName, email: uniqueName?.contains("@") == true ? uniqueName : nil)
    }
}

private struct Pull: Decodable, Sendable {
    struct Commit: Decodable, Sendable { let commitId: String }
    struct Repository: Decodable, Sendable {
        struct Project: Decodable, Sendable { let id: String, name: String }
        let id: String, name: String, project: Project
    }
    struct Fork: Decodable, Sendable { let repository: Repository? }
    struct Label: Decodable, Sendable { let name: String, active: Bool? }
    struct Reviewer: Decodable, Sendable {
        let id: String, displayName: String?, uniqueName: String?, isContainer: Bool?, vote: Int?, isRequired: Bool?, hasDeclined: Bool?
        var review: PullRequestEvent.Review? { PullRequestEvent.Review(vote: vote ?? 0) }
        var user: PullRequest.User { Identity(id: id, displayName: displayName, providerDisplayName: nil, uniqueName: uniqueName, isContainer: nil).model }
    }
    let pullRequestId: Int, title: String?, description: String?, status: String, isDraft: Bool?, createdBy: Identity, creationDate: Date, closedDate: Date?
    let sourceRefName: String, targetRefName: String, mergeStatus: String?, mergeFailureMessage: String?, autoCompleteSetBy: Identity?
    let lastMergeSourceCommit: Commit?, lastMergeTargetCommit: Commit?, repository: Repository, forkSource: Fork?, labels: [Label]?, reviewers: [Reviewer]?

    func model(_ context: GitHostingContext) -> PullRequest {
        func name(_ repository: Repository) -> String { "\(context.organization ?? "")/\(repository.project.name)/\(repository.name)" }
        // An address can have the old name, and a fork is told by comparing the two.
        let own = context.fullName ?? name(repository), people = (reviewers ?? []).filter { $0.hasDeclined != true }
        let waiting = people.filter { $0.review == nil }
        let decision: PullRequest.ReviewDecision = if people.contains(where: { $0.review == .changesRequested }) { .changesRequested }
            else if waiting.contains(where: { $0.isRequired == true }) { .reviewRequired }
            else if people.contains(where: { $0.review == .approved }) { .approved }
            else { people.isEmpty ? .notRequired : .reviewRequired }
        let mergeState: PullRequest.MergeState = switch mergeStatus {
        case "succeeded": .clean
        case "conflicts": .conflicts
        case "rejectedByPolicy", "failure": .blocked
        default: .unknown
        }
        var item = PullRequest(
            number: pullRequestId, hostID: [repository.project.id, repository.id, "\(pullRequestId)"].joined(separator: "%2F"), title: title ?? "",
            body: description ?? "", author: createdBy.model,
            state: status == "completed" ? .merged : status == "abandoned" ? .closed : isDraft == true ? .draft : .open,
            source: .init(name: sourceRefName.branchName, sha: lastMergeSourceCommit?.commitId ?? "", repository: forkSource.map { $0.repository.map(name) } ?? own),
            target: .init(name: targetRefName.branchName, sha: lastMergeTargetCommit?.commitId ?? "", repository: own),
            // There is no date of the last change.
            created: creationDate, updated: closedDate ?? creationDate, closed: closedDate,
            labels: (labels ?? []).filter { $0.active != false }.map { .init(name: $0.name, color: "") }, assignees: [],
            requestedReviewers: waiting.filter { $0.isContainer != true }.map(\.user),
            requestedTeams: waiting.filter { $0.isContainer == true }.map { $0.displayName ?? "" },
            reviewDecision: decision, mergeState: mergeState, webURL: context.webURL.appending(path: "pullrequest/\(pullRequestId)")
        )
        item.isAutoMergeOn = autoCompleteSetBy.map { $0.id != Identity.nobody } ?? false
        // The fork itself says who may push to it.
        item.allowsEdits = true
        item.reviewers = people.map { .init(user: $0.user, isTeam: $0.isContainer == true, review: $0.review) }
        return item
    }
}

private extension PullRequestEvent.Review {
    /// 10 approved, 5 approved with suggestions, -5 waiting for the author, -10 rejected.
    init?(vote: Int) {
        if vote == 0 { return nil }
        self = vote > 0 ? .approved : .changesRequested
    }
}

private struct PushedCommit: Decodable, Sendable {
    struct Person: Decodable, Sendable { let name: String? }
    let commitId: String, comment: String?, author: Person?
}

/// A push to the source branch.
private struct Iteration: Decodable, Sendable {
    let id: Int, author: Identity, createdDate: Date, reason: String?, sourceRefCommit: PushedCommit?, commits: [PushedCommit]?
}

private struct Changes: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        struct Item: Decodable, Sendable { let path: String? }
        let changeTrackingId: Int?, item: Item?
    }
    let changeEntries: [Entry]
}

private struct Status: Decodable, Sendable {
    struct Context: Decodable, Sendable {
        let name: String, genre: String?
        var title: String { [genre, name].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "/") }
    }
    let state: String?, description: String?, context: Context, targetUrl: String?, creationDate: Date?, updatedDate: Date?
    var date: Date { updatedDate ?? creationDate ?? .distantPast }

    var check: PullRequestCheck {
        let state: PullRequestCheck.State = switch state {
        case "succeeded": .passing
        case "failed", "error": .failing
        case "pending": .pending
        default: .neutral
        }
        return PullRequestCheck(name: context.title, state: state, url: targetUrl.flatMap(URL.init(string:)), started: creationDate, completed: state == .pending ? nil : updatedDate)
    }
}

/// A rule of the target branch and how this pull request does.
private struct Policy: Decodable, Sendable {
    enum Kind: String {
        case approvals = "fa4e907d-c16b-4a4c-9dfa-4906e5d171dd", reviewers = "fd2167ab-b0be-447a-8ec8-39368250530e"
        case build = "0609b952-1397-4640-95ec-e00a01b2c241", status = "cbdc66da-9728-4af8-aada-9a5a32e4a226"
        case comments = "c6a1889d-b943-4856-b76f-9e46bb6b0df2", workItems = "40e92b44-2fe1-4dd6-b3d8-74a9c21d0c6e"
        case mergeStrategy = "fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"
    }
    struct Configuration: Decodable, Sendable {
        struct Settings: Decodable, Sendable {
            let displayName: String?, defaultDisplayName: String?, statusName: String?, statusGenre: String?, minimumApproverCount: Int?
            let useSquashMerge: Bool?, allowNoFastForward: Bool?, allowSquash: Bool?, allowRebase: Bool?, allowRebaseMerge: Bool?
        }
        struct Kind: Decodable, Sendable { let id: String, displayName: String? }
        let isEnabled: Bool?, isBlocking: Bool?, type: Kind, settings: Settings?
    }
    struct Context: Decodable, Sendable { let buildId: Int?, buildDefinitionName: String? }
    let status: String?, configuration: Configuration, context: Context?, startedDate: Date?, completedDate: Date?

    var kind: Kind? { Kind(rawValue: configuration.type.id.lowercased()) }
    var isCheck: Bool { kind == .build || kind == .status }
    var isAboutReviewers: Bool { kind == .approvals || kind == .reviewers }
    var isUnmet: Bool { configuration.isBlocking != false && !["approved", "notApplicable"].contains(status) }

    var name: String {
        let settings = configuration.settings
        let status = settings?.statusName.map { Status.Context(name: $0, genre: settings?.statusGenre).title }
        return [settings?.displayName, settings?.defaultDisplayName, status, context?.buildDefinitionName, configuration.type.displayName]
            .compactMap(\.self).first { !$0.isEmpty } ?? "Policy"
    }

    var state: PullRequestCheck.State {
        switch status {
        case "approved": .passing
        case "rejected", "broken": .failing
        case "queued", "running": .pending
        default: .neutral
        }
    }

    func check(_ host: GitHostingContext) -> PullRequestCheck? {
        guard isCheck else { return nil }
        return PullRequestCheck(
            name: name, state: state, url: context?.buildId.flatMap { URL(string: "\(host.azureProjectURL)/_build/results?buildId=\($0)") },
            started: startedDate, completed: state == .pending ? nil : completedDate
        )
    }
}

/// A conversation, or something the system wrote down.
private struct Thread: Decodable, Sendable {
    struct Comment: Decodable, Sendable {
        let id: Int, content: String?, author: Identity, publishedDate: Date, commentType: String?, isDeleted: Bool?
    }
    struct Position: Decodable, Sendable { let line: Int }
    struct Place: Decodable, Sendable {
        let filePath: String?, leftFileStart: Position?, leftFileEnd: Position?, rightFileStart: Position?, rightFileEnd: Position?
    }
    /// A number or a text, even for the same property.
    struct Value: Decodable, Sendable {
        let text: String
        enum CodingKeys: String, CodingKey { case value = "$value" }
        init(from decoder: any Decoder) throws {
            guard let value = try? decoder.container(keyedBy: CodingKeys.self) else { text = ""; return }
            text = (try? value.decode(String.self, forKey: .value)) ?? (try? value.decode(Int.self, forKey: .value)).map(String.init) ?? ""
        }
    }
    let id: Int, status: String?, comments: [Comment], publishedDate: Date, isDeleted: Bool?
    let threadContext: Place?, properties: [String: Value]?, identities: [String: Identity]?

    /// Empty for what the system wrote.
    var written: [Comment] { property("ThreadType") != nil ? [] : comments.filter { $0.isDeleted != true && $0.commentType != "system" } }

    /// These names are not documented, but every client reads them. `identities` has the people by number.
    private func property(_ name: String) -> String? { properties?["CodeReview\(name)"].map(\.text) }
    private func person(_ name: String) -> PullRequest.User? { property(name).flatMap { identities?[$0]?.model } }
    private func isOn(_ name: String) -> Bool { ["1", "true"].contains(property(name)?.lowercased()) }

    var actor: PullRequest.User {
        ["VotedByIdentity", "ReviewersUpdatedByIdentity", "StatusUpdatedByIdentity"].lazy.compactMap(person).first ?? comments.first?.author.model ?? .init(login: "")
    }

    /// nil for a conversation, and for what Cairn does not show.
    var kind: PullRequestEvent.Kind? {
        switch property("ThreadType") {
        case "VoteUpdate": property("VoteResult").flatMap { Int($0) }.flatMap(PullRequestEvent.Review.init(vote:)).map { .review($0, body: "") }
        case "StatusUpdate":
            switch property("Status") {
            case "Completed": .merge(sha: property("StatusUpdateAssociatedCommit"))
            case "Abandoned": .close
            case "Active": .reopen
            default: nil
            }
        case "IsDraftUpdate": .draft(isOn("IsDraftNowSet"))
        case "ReviewersUpdate":
            switch (Int(property("ReviewersUpdatedNumAdded") ?? "") ?? 0, Int(property("ReviewersUpdatedNumRemoved") ?? "") ?? 0) {
            // Who votes becomes a reviewer, which the vote says already.
            case (1, 0): person("ReviewersUpdatedAddedIdentity").flatMap { $0 == actor ? nil : .reviewRequest($0.shownName, isAdded: true) }
            case (0, 1): person("ReviewersUpdatedRemovedIdentity").map { .reviewRequest($0.shownName, isAdded: false) }
            case (let added, 0) where added > 1: .reviewRequest("\(added) reviewers", isAdded: true)
            default: nil
            }
        default: nil
        }
    }
}
