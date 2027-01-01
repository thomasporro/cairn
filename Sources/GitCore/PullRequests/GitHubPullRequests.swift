import Foundation

/// Pull requests of GitHub and GitHub Enterprise. REST where it can, because that also works without an account and has
/// a cache; GraphQL for review decisions, threads and drafts, which REST does not have.
struct GitHubPullRequests: PullRequestProvider {
    let context: GitHostingContext
    /// The repository with the source branches: a fork, or the same as `context`.
    let source: GitHostingContext
    /// `owner/name` of `context`.
    let repository: String
    let client: PullRequestClient

    var hasAccount: Bool { client.account != nil }
    private var root: String { "/repos/\(repository)" }
    private func pull(_ number: Int) -> String { "\(root)/pulls/\(number)" }

    // MARK: Read

    func list(state: PullRequestListState?, filter: PullRequestFilter, since: Date? = nil) async throws -> [PullRequest] {
        let me = filter.needsLogin ? try await login() : nil
        let query = ["state": state?.rawValue ?? "all", "sort": "updated", "direction": "desc"]
        let all = try await client.list(
            "\(root)/pulls", query, until: { since != nil && $0.last.map { $0.updated < since! } == true }
        ) { (page: [Pull]) in page.map(\.model) }
        return await withChecks(withDecisions(all.filter { filter.includes($0, login: me) && $0.updated >= since ?? .distantPast }))
    }

    func login() async throws -> String {
        try client.requireAccount()
        return (try await client.get("/user") as User).login
    }

    func get(_ number: Int) async throws -> PullRequest {
        let pull: Pull = try await client.get(pull(number))
        return await withDecisions([pull.model])[0]
    }

    func forBranch(_ branch: String, into target: String) async throws -> PullRequest? {
        let query = ["state": "open", "base": target, "head": "\(source.organization ?? ""):\(branch)"]
        let found: [Pull] = try await client.get("\(root)/pulls", query)
        // The owner can have two forks, and GitHub leaves out a filter it does not understand.
        let own = "\(source.organization ?? "")/\(source.repository ?? "")"
        guard let match = found.map(\.model).first(where: {
            $0.source.name == branch && $0.target.name == target && $0.source.repository?.lowercased() == own.lowercased()
        }) else { return nil }
        return await withDecisions([match])[0]
    }

    func choices() async throws -> PullRequestChoices {
        struct Repository: Decodable {
            struct Permissions: Decodable { let push: Bool?, triage: Bool? }
            let permissions: Permissions?
        }
        var choices = PullRequestChoices()
        let rights = (try await client.get(root) as Repository).permissions
        guard rights?.push == true || rights?.triage == true else { return choices }
        // shortcut: the first 500 of each, ask GitHub's search when a team is larger.
        func all<Item: Decodable>(_ path: String) async throws -> [Item] {
            do { return try await client.list("\(root)/\(path)") { (page: [Item]) in page } } catch PullRequestError.missingPermission { return [] }
        }
        async let people: [User] = all("assignees"), labels: [Pull.Label] = all("labels")
        let me = try await login()
        choices.assignees = try await people.map(\.model)
        choices.reviewers = choices.assignees.filter { $0.login != me }
        choices.labels = try await labels.map { .init(name: $0.name, color: $0.color) }
        return choices
    }

    /// Adds what the REST list lacks. Left unknown without an account, or when the token may not ask.
    private func withDecisions(_ list: [PullRequest]) async -> [PullRequest] {
        struct Node: Decodable { let id: String?, reviewDecision: String?, mergeStateStatus: String? }
        let nodes: [String: Node] = await openNodes(of: list, "id reviewDecision mergeStateStatus", id: \.id)
        return list.map { item in
            guard let node = nodes[item.hostID] else { return item }
            var item = item
            item.reviewDecision = Self.reviewDecision(node.reviewDecision)
            item.mergeState = Self.mergeState(node.mergeStateStatus)
            return item
        }
    }

    private static func reviewDecision(_ word: String?) -> PullRequest.ReviewDecision {
        switch word {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .reviewRequired
        default: .notRequired
        }
    }

    /// Asked apart from the decisions: a fine-grained token may not read the checks of a private repository,
    /// and GitHub then refuses the whole answer.
    private func withChecks(_ list: [PullRequest]) async -> [PullRequest] {
        struct Node: Decodable {
            struct Commits: Decodable {
                struct Item: Decodable { let commit: Commit }
                struct Commit: Decodable { let statusCheckRollup: Rollup? }
                struct Rollup: Decodable { let state: String }
                let nodes: [Item]
            }
            let id: String?, commits: Commits?
        }
        let nodes: [String: Node] = await openNodes(of: list, "id commits(last:1){nodes{commit{statusCheckRollup{state}}}}", id: \.id)
        return list.map { item in
            guard let state = nodes[item.hostID]?.commits?.nodes.first?.commit.statusCheckRollup?.state else { return item }
            var item = item
            item.checks = Self.checkState(state == "EXPECTED" ? "pending" : state.lowercased())
            return item
        }
    }

    /// `fields` of the open pull requests in `list`, by id. Empty when it is refused.
    private func openNodes<Node: Decodable>(of list: [PullRequest], _ fields: String, id: (Node) -> String?) async -> [String: Node] {
        let ids = list.filter { $0.state == .open || $0.state == .draft }.map(\.hostID)
        var nodes: [String: Node] = [:]
        guard hasAccount else { return nodes }
        for start in stride(from: 0, to: ids.count, by: 100) {
            let answer: Nodes<Node>? = try? await client.query(
                "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{\(fields)}}}", ["ids": Array(ids[start..<min(start + 100, ids.count)])]
            )
            guard let answer else { break }
            for case let node? in answer.nodes { if let id = id(node) { nodes[id] = node } }
        }
        return nodes
    }

    /// REST and GraphQL use the same words. A failing check that is not required does not stop a merge ("unstable").
    static func mergeState(_ word: String?) -> PullRequest.MergeState {
        switch word?.lowercased() {
        case "clean", "has_hooks", "unstable": .clean
        case "dirty": .conflicts
        case "blocked", "draft": .blocked
        case "behind": .behind
        default: .unknown
        }
    }

    func checks(of pullRequest: PullRequest) async throws -> PullRequestChecks { try await checks(pullRequest.source.sha) }

    func checks(_ sha: String) async throws -> PullRequestChecks {
        struct Runs: Decodable {
            struct Run: Decodable {
                let name: String, status: String, conclusion: String?, details_url: String?, html_url: String?
                let started_at: Date?, completed_at: Date?
            }
            let check_runs: [Run]
        }
        struct Statuses: Decodable {
            struct Status: Decodable { let context: String, state: String, target_url: String?, created_at: Date?, updated_at: Date? }
            let statuses: [Status]
        }
        var checks: [PullRequestCheck] = [], refusals: [any Error] = []
        // GitHub has no permission for check runs that a fine-grained token could get, and two sources either way.
        do {
            checks += try await client.list("\(root)/commits/\(sha)/check-runs") { (page: Runs) in page.check_runs.map {
                PullRequestCheck(
                    name: $0.name, state: Self.checkState($0.status == "completed" ? $0.conclusion : "pending"),
                    url: ($0.html_url ?? $0.details_url).flatMap(URL.init(string:)), started: $0.started_at, completed: $0.completed_at
                )
            } }
        } catch let error as PullRequestError {
            guard case .missingPermission = error else { throw error }
            refusals.append(error)
        }
        do {
            checks += try await client.list("\(root)/commits/\(sha)/status") { (page: Statuses) in page.statuses.map {
                let state = Self.checkState($0.state)
                return PullRequestCheck(
                    name: $0.context, state: state, url: $0.target_url.flatMap(URL.init(string:)),
                    started: $0.created_at, completed: state == .pending ? nil : $0.updated_at
                )
            } }
        } catch let error as PullRequestError {
            guard case .missingPermission = error else { throw error }
            refusals.append(error)
        }
        if refusals.count == 2 { throw refusals[1] }
        return PullRequestChecks(checks: checks, isComplete: refusals.isEmpty)
    }

    private static func checkState(_ word: String?) -> PullRequestCheck.State {
        switch word {
        case "success": .passing
        case "pending": .pending
        case "failure", "error", "timed_out", "action_required", "startup_failure", "cancelled": .failing
        default: .neutral
        }
    }

    func timeline(_ number: Int) async throws -> [PullRequestEvent] {
        // The oldest come first, so stopping early would hide the newest. shortcut: 3000 entries, more than GitHub's own
        // limit of 2500 comments.
        try await client.list("\(root)/issues/\(number)/timeline", pages: 30) { (page: [Event]) in page.compactMap(\.model) }
    }

    func access(_ number: Int) async throws -> PullRequestAccess? {
        struct Answer: Decodable {
            struct Viewer: Decodable { let login: String }
            struct Repository: Decodable { let pullRequest: Pull, viewerPermission: String? }
            struct Pull: Decodable { let viewerCanUpdate: Bool, viewerCanClose: Bool, viewerCanReopen: Bool }
            let viewer: Viewer, repository: Repository
        }
        let answer: Answer? = try await optional("""
        query($owner:String!,$name:String!,$number:Int!){viewer{login} repository(owner:$owner,name:$name){pullRequest(number:$number){\
        viewerCanUpdate viewerCanClose viewerCanReopen} viewerPermission}}
        """, number)
        return answer.map {
            let pull = $0.repository.pullRequest
            return PullRequestAccess(
                login: $0.viewer.login, canEdit: pull.viewerCanUpdate, canClose: pull.viewerCanClose, canReopen: pull.viewerCanReopen,
                canMerge: Self.canWrite($0.repository.viewerPermission)
            )
        }
    }

    /// Asked apart: a token needs one more permission for issues, and GitHub refuses the whole answer without it.
    func issues(_ number: Int) async throws -> [PullRequestIssue] {
        struct Answer: Decodable {
            struct Repository: Decodable { let pullRequest: Pull }
            struct Pull: Decodable { let closingIssuesReferences: Issues }
            struct Issues: Decodable { let nodes: [Issue?] }
            struct Issue: Decodable {
                struct Repository: Decodable { let nameWithOwner: String }
                let number: Int, title: String, url: URL, repository: Repository
            }
            let repository: Repository
        }
        let answer: Answer? = try await optional("""
        query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){\
        closingIssuesReferences(first:50){nodes{number title url repository{nameWithOwner}}}}}}
        """, number)
        return (answer?.repository.pullRequest.closingIssuesReferences.nodes ?? []).compactMap(\.self).map {
            let name = $0.repository.nameWithOwner
            return PullRequestIssue(title: $0.title, reference: "\(name.lowercased() == repository.lowercased() ? "" : name)#\($0.number)", webURL: $0.url)
        }
    }

    /// For what the page can do without.
    private func optional<Answer: Decodable>(_ text: String, _ number: Int) async throws -> Answer? {
        do { return try await client.query(text, names(number)) } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return nil
        }
    }

    func reviewThreads(_ number: Int) async throws -> [PullRequestThread] {
        struct Answer: Decodable {
            struct Repository: Decodable { let pullRequest: Pull }
            struct Pull: Decodable { let reviewThreads: Threads }
            struct Threads: Decodable { let nodes: [Thread], pageInfo: PageInfo }
            struct PageInfo: Decodable { let hasNextPage: Bool, endCursor: String? }
            struct Thread: Decodable {
                let id: String, isResolved: Bool, isOutdated: Bool, path: String, diffSide: String
                let line: Int?, startLine: Int?, originalLine: Int?, comments: Comments, resolvedBy: Comment.Author?
            }
            struct Comments: Decodable { let nodes: [Comment] }
            struct Comment: Decodable {
                struct Author: Decodable { let login: String, avatarUrl: String? }
                let id: String, body: String, createdAt: Date, url: String?, diffHunk: String, author: Author?
            }
            let repository: Repository
        }
        // shortcut: the first 100 comments of a thread, page through them if anyone writes more.
        let text = """
        query($owner:String!,$name:String!,$number:Int!,$after:String){repository(owner:$owner,name:$name){pullRequest(number:$number){\
        reviewThreads(first:100,after:$after){pageInfo{hasNextPage endCursor} nodes{id isResolved isOutdated path diffSide line startLine \
        originalLine resolvedBy{login} comments(first:100){nodes{id body createdAt url diffHunk author{login avatarUrl}}}}}}}}
        """
        var all: [PullRequestThread] = [], after: String?
        repeat {
            var variables = names(number)
            variables["after"] = after
            let answer: Answer = try await client.query(text, variables)
            let page = answer.repository.pullRequest.reviewThreads
            all += page.nodes.map { thread in
                PullRequestThread(
                    id: thread.id, path: thread.path, side: .init(rawValue: thread.diffSide) ?? .right, line: thread.line,
                    startLine: thread.startLine, originalLine: thread.originalLine, diffHunk: thread.comments.nodes.first?.diffHunk ?? "",
                    isResolved: thread.isResolved, isOutdated: thread.isOutdated,
                    comments: thread.comments.nodes.map {
                        .init(
                            id: $0.id, body: $0.body,
                            author: User(login: $0.author?.login ?? User.ghost, avatar_url: $0.author?.avatarUrl).model,
                            created: $0.createdAt, webURL: $0.url.flatMap(URL.init(string:))
                        )
                    },
                    resolvedBy: thread.resolvedBy?.login
                )
            }
            after = page.pageInfo.hasNextPage ? page.pageInfo.endCursor : nil
        } while after != nil
        return all
    }

    private func names(_ number: Int) -> [String: any Sendable] {
        ["owner": context.organization ?? "", "name": context.repository ?? "", "number": number]
    }

    func refspec(_ pullRequest: PullRequest) -> String? { "refs/pull/\(pullRequest.number)/head" }

    // MARK: Write

    func create(_ new: NewPullRequest) async throws -> PullRequest {
        var body: [String: any Sendable] = ["title": new.title, "body": new.body, "base": new.target, "head": new.source, "draft": new.isDraft]
        let owner = source.organization ?? "", name = source.repository ?? ""
        if "\(owner)/\(name)".lowercased() != repository.lowercased() {
            body["head"] = "\(owner):\(new.source)"
            // Two repositories of one owner.
            if owner.lowercased() == context.organization?.lowercased() { body["head_repo"] = name }
        }
        return try client.decode(await client.write("POST", "\(root)/pulls", body), as: Pull.self).model
    }

    func update(_ pullRequest: PullRequest, _ change: PullRequestChange) async throws -> PullRequest {
        let number = pullRequest.number
        var fields: [String: any Sendable] = [:]
        fields["title"] = change.title
        fields["body"] = change.body
        if !fields.isEmpty { try await client.write("PATCH", pull(number), fields) }
        if let labels = change.labels { try await client.write("PUT", "\(root)/issues/\(number)/labels", ["labels": labels]) }
        if let assignees = change.assignees { try await client.write("PATCH", "\(root)/issues/\(number)", ["assignees": assignees]) }
        if let wanted = change.reviewers {
            let now = pullRequest.requestedReviewers.map(\.login)
            func missing(_ list: [String], in other: [String]) -> [String] {
                list.filter { login in !other.contains { $0.caseInsensitiveCompare(login) == .orderedSame } }
            }
            let added = missing(wanted, in: now), removed = missing(now, in: wanted)
            if !added.isEmpty { try await client.write("POST", "\(pull(number))/requested_reviewers", ["reviewers": added]) }
            if !removed.isEmpty { try await client.write("DELETE", "\(pull(number))/requested_reviewers", ["reviewers": removed]) }
        }
        if let isDraft = change.isDraft, isDraft != (pullRequest.state == .draft) {
            try await mutate(isDraft ? "convertPullRequestToDraft" : "markPullRequestReadyForReview", ["pullRequestId": pullRequest.hostID])
        }
        return try await get(number)
    }

    func close(_ number: Int) async throws { try await client.write("PATCH", pull(number), ["state": "closed"]) }
    func reopen(_ number: Int) async throws { try await client.write("PATCH", pull(number), ["state": "open"]) }

    func submitReview(_ review: PullRequestReview, on number: Int) async throws {
        let event = switch review.verdict {
        case .comment: "COMMENT"
        case .approve: "APPROVE"
        case .requestChanges: "REQUEST_CHANGES"
        }
        let comments = review.comments.map { comment in
            var item: [String: any Sendable] = ["path": comment.path, "body": comment.body, "side": comment.side.rawValue, "line": comment.line]
            if let start = comment.startLine, start != comment.line { (item["start_line"], item["start_side"]) = (start, comment.side.rawValue) }
            return item
        }
        try await client.write("POST", "\(pull(number))/reviews", ["event": event, "body": review.body, "commit_id": review.sha, "comments": comments])
    }

    func addComment(_ body: String, on number: Int) async throws {
        try await client.write("POST", "\(root)/issues/\(number)/comments", ["body": body])
    }

    func reply(_ body: String, to thread: PullRequestThread) async throws {
        try await mutate("addPullRequestReviewThreadReply", ["pullRequestReviewThreadId": thread.id, "body": body])
    }

    func setResolved(_ isResolved: Bool, _ thread: PullRequestThread) async throws {
        try await mutate(isResolved ? "resolveReviewThread" : "unresolveReviewThread", ["threadId": thread.id])
    }

    func setViewed(_ isViewed: Bool, _ path: String, on pullRequest: PullRequest) async throws {
        try await mutate(isViewed ? "markFileAsViewed" : "unmarkFileAsViewed", ["pullRequestId": pullRequest.hostID, "path": path])
    }

    private func mutate(_ name: String, _ input: [String: any Sendable]) async throws {
        struct Answer: Decodable {}
        let type = name.prefix(1).uppercased() + name.dropFirst() + "Input"
        let _: Answer = try await client.query("mutation($input:\(type)!){\(name)(input:$input){clientMutationId}}", ["input": input])
    }

    func mergeOptions(_ number: Int) async throws -> PullRequestMergeOptions {
        struct Answer: Decodable {
            struct Pull: Decodable {
                let mergeStateStatus: String, viewerCanMergeAsAdmin: Bool, headRefOid: String, viewerCanEnableAutoMerge: Bool, viewerCanUpdateBranch: Bool
                let isMergeQueueEnabled: Bool, reviewDecision: String?, mergeTitle: String, mergeBody: String, squashTitle: String, squashBody: String
            }
            struct Repository: Decodable {
                let mergeCommitAllowed: Bool, squashMergeAllowed: Bool, rebaseMergeAllowed: Bool, deleteBranchOnMerge: Bool
                let viewerDefaultMergeMethod: String, viewerPermission: String?, pullRequest: Pull
            }
            let repository: Repository
        }
        async let rules = mergeRules(number)
        let answer: Answer = try await client.query("""
        query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){viewerPermission mergeCommitAllowed squashMergeAllowed \
        rebaseMergeAllowed deleteBranchOnMerge viewerDefaultMergeMethod pullRequest(number:$number){mergeStateStatus viewerCanMergeAsAdmin \
        headRefOid viewerCanEnableAutoMerge viewerCanUpdateBranch isMergeQueueEnabled reviewDecision \
        mergeTitle:viewerMergeHeadlineText(mergeType:MERGE) mergeBody:viewerMergeBodyText(mergeType:MERGE) \
        squashTitle:viewerMergeHeadlineText(mergeType:SQUASH) squashBody:viewerMergeBodyText(mergeType:SQUASH)}}}
        """, names(number))
        let repository = answer.repository, pull = repository.pullRequest
        let methods: [(PullRequestMergeMethod, Bool)] = [
            (.merge, repository.mergeCommitAllowed), (.squash, repository.squashMergeAllowed), (.rebase, repository.rebaseMergeAllowed),
        ]
        return try await PullRequestMergeOptions(
            methods: methods.filter(\.1).map(\.0), preferred: .init(rawValue: repository.viewerDefaultMergeMethod.lowercased()),
            deletesBranch: repository.deleteBranchOnMerge, state: Self.mergeState(pull.mergeStateStatus),
            canBypass: pull.viewerCanMergeAsAdmin, head: pull.headRefOid, canMerge: Self.canWrite(repository.viewerPermission),
            canAutoMerge: pull.viewerCanEnableAutoMerge, canUpdateBranch: pull.viewerCanUpdateBranch, usesQueue: pull.isMergeQueueEnabled,
            reviewDecision: Self.reviewDecision(pull.reviewDecision), rules: rules,
            texts: [.merge: .init(title: pull.mergeTitle, message: pull.mergeBody), .squash: .init(title: pull.squashTitle, message: pull.squashBody)]
        )
    }

    /// true when GitHub did not tell: it refuses then.
    private static func canWrite(_ permission: String?) -> Bool { permission.map { ["ADMIN", "MAINTAIN", "WRITE"].contains($0) } ?? true }

    /// Asked apart, because the merge works without knowing them.
    private func mergeRules(_ number: Int) async throws -> PullRequestMergeRules? {
        struct Answer: Decodable {
            struct Repository: Decodable { let pullRequest: Pull }
            struct Pull: Decodable { let baseRef: Ref? }
            struct Ref: Decodable { let refUpdateRule: Rule? }
            struct Rule: Decodable { let requiredApprovingReviewCount: Int?, requiredStatusCheckContexts: [String?]?, requiresConversationResolution: Bool }
            let repository: Repository
        }
        let answer: Answer? = try await optional("""
        query Rules($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){\
        baseRef{refUpdateRule{requiredApprovingReviewCount requiredStatusCheckContexts requiresConversationResolution}}}}}
        """, number)
        return answer?.repository.pullRequest.baseRef?.refUpdateRule.map {
            PullRequestMergeRules(
                approvals: $0.requiredApprovingReviewCount ?? 0, checks: ($0.requiredStatusCheckContexts ?? []).compactMap { $0 },
                conversations: $0.requiresConversationResolution
            )
        }
    }

    func merge(_ number: Int, _ merge: PullRequestMerge) async throws {
        var body: [String: any Sendable] = ["merge_method": merge.method.rawValue, "sha": merge.sha]
        body["commit_title"] = merge.title
        body["commit_message"] = merge.message
        try await client.write("PUT", "\(pull(number))/merge", body)
    }

    func setAutoMerge(_ merge: PullRequestMerge?, on pullRequest: PullRequest) async throws {
        guard let merge else { return try await mutate("disablePullRequestAutoMerge", ["pullRequestId": pullRequest.hostID]) }
        var input: [String: any Sendable] = [
            "pullRequestId": pullRequest.hostID, "mergeMethod": merge.method.rawValue.uppercased(), "expectedHeadOid": merge.sha,
        ]
        input["commitHeadline"] = merge.title
        input["commitBody"] = merge.message
        try await mutate("enablePullRequestAutoMerge", input)
    }

    func updateBranch(_ pullRequest: PullRequest) async throws {
        try await mutate("updatePullRequestBranch", ["pullRequestId": pullRequest.hostID, "expectedHeadOid": pullRequest.source.sha])
    }

    func deleteBranch(_ name: String) async throws {
        let path = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~/"))) ?? name
        try await client.write("DELETE", "\(root)/git/refs/heads/\(path)", [:])
    }
}

// MARK: - Answers

private struct Nodes<Node: Decodable>: Decodable { let nodes: [Node?] }

private struct User: Decodable {
    /// What GitHub shows for a deleted user.
    static let ghost = "ghost"
    let login: String, avatar_url: String?
    var model: PullRequest.User { .init(login: login, avatarURL: avatar_url.flatMap(URL.init(string:))) }
}

private struct Pull: Decodable {
    struct Label: Decodable { let name: String, color: String }
    struct Team: Decodable { let name: String }
    struct Branch: Decodable {
        struct Repository: Decodable { let full_name: String }
        let ref: String, sha: String, repo: Repository?
        var model: PullRequest.Branch { .init(name: ref, sha: sha, repository: repo?.full_name) }
    }
    let number: Int, node_id: String, title: String, body: String?, user: User?, state: String, draft: Bool?, merged_at: Date?, closed_at: Date?
    let head: Branch, base: Branch, created_at: Date, updated_at: Date, html_url: URL, mergeable_state: String?, commits: Int?
    let labels: [Label], assignees: [User]?, requested_reviewers: [User]?, requested_teams: [Team]?, auto_merge: AutoMerge?, maintainer_can_modify: Bool?
    struct AutoMerge: Decodable {}

    var model: PullRequest {
        PullRequest(
            number: number, hostID: node_id, title: title, body: body ?? "", author: (user ?? User(login: User.ghost, avatar_url: nil)).model,
            state: merged_at != nil ? .merged : state == "closed" ? .closed : draft == true ? .draft : .open,
            source: head.model, target: base.model, created: created_at, updated: updated_at, closed: closed_at,
            labels: labels.map { .init(name: $0.name, color: $0.color) }, assignees: (assignees ?? []).map(\.model),
            requestedReviewers: (requested_reviewers ?? []).map(\.model), requestedTeams: (requested_teams ?? []).map(\.name),
            reviewDecision: nil, mergeState: GitHubPullRequests.mergeState(mergeable_state), commitCount: commits, webURL: html_url, isAutoMergeOn: auto_merge != nil,
            allowsEdits: maintainer_can_modify == true
        )
    }
}

/// One entry of the timeline. Which fields it has depends on `event`.
private struct Event: Decodable {
    struct Person: Decodable { let name: String?, date: Date? }
    let event: String?, node_id: String?, body: String?, state: String?, sha: String?, message: String?, commit_id: String?, html_url: String?
    let user: User?, actor: User?, author: Person?, committer: Person?, created_at: Date?, submitted_at: Date?
    struct Named: Decodable { let name: String }
    struct Rename: Decodable { let from: String, to: String }
    let label: Named?, assignee: User?, requested_reviewer: User?, requested_team: Named?, rename: Rename?

    var model: PullRequestEvent? {
        let kind: PullRequestEvent.Kind
        switch event {
        case "commented": kind = .comment(body: body ?? "")
        case "reviewed":
            let review: PullRequestEvent.Review
            switch state?.lowercased() {
            case "approved": review = .approved
            case "changes_requested": review = .changesRequested
            case "commented": review = .commented
            case "dismissed": review = .dismissed
            default: return nil // Mine, not sent yet.
            }
            kind = .review(review, body: body ?? "")
        case "committed": kind = .commit(sha: sha ?? "", message: message ?? "")
        case "head_ref_force_pushed": kind = .forcePush(sha: commit_id)
        case "labeled", "unlabeled":
            guard let label else { return nil }
            kind = .label(label.name, isAdded: event == "labeled")
        case "review_requested", "review_request_removed":
            guard let name = requested_reviewer?.login ?? requested_team?.name else { return nil }
            kind = .reviewRequest(name, isAdded: event == "review_requested")
        case "assigned", "unassigned":
            guard let assignee else { return nil }
            kind = .assignment(assignee.login, isAdded: event == "assigned")
        case "renamed":
            guard let rename else { return nil }
            kind = .rename(from: rename.from, to: rename.to)
        case "merged": kind = .merge(sha: commit_id)
        case "closed": kind = .close
        case "reopened": kind = .reopen
        case "ready_for_review": kind = .draft(false)
        case "convert_to_draft": kind = .draft(true)
        case "head_ref_deleted": kind = .branchDeletion
        default: return nil
        }
        guard let id = node_id ?? sha, let date = submitted_at ?? created_at ?? committer?.date else { return nil }
        let person = event == "committed" ? User(login: author?.name ?? "", avatar_url: nil) : user ?? actor ?? User(login: User.ghost, avatar_url: nil)
        return PullRequestEvent(id: id, kind: kind, author: person.model, date: date, webURL: html_url.flatMap(URL.init(string:)), commit: event == "reviewed" ? commit_id : nil)
    }
}
