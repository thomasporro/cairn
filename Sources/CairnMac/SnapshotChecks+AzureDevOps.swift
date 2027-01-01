import AppKit
import GitCore

/// The page of a pull request on a made-up Azure DevOps.
extension SnapshotChecks {
    /// The remotes of the repository, which these pages change in memory only.
    private static var remotesBefore: [Remote]?

    static func clearAzure(model: RepoModel) {
        if let remotes = remotesBefore { model.remotes = remotes }
        remotesBefore = nil
    }

    static func openAzure(_ name: String, model: RepoModel) async {
        clearPullRequests(model: model)
        clearAccounts()
        remotesBefore = model.remotes
        model.remotes = model.remotes.map { $0.name == "origin" ? Remote(name: "origin", url: "https://dev.azure.com/contoso/Design/_git/cairn-demo") : $0 }
        let source = model.branches.first { $0.isLocal && $0.name == "feature/design-tokens" }?.head ?? ""
        RepoModel.pullRequestSend = { request in
            (Data(azureAnswer(request.url!.path(), source: source).utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        try? HostingAccountsModel.shared.add(provider: .azureDevOps, host: "", organization: "contoso", username: "bob", token: "test-token")
        model.pullRequestAccountChanged()
        for _ in 0..<50 where model.pullRequests.open.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        guard let item = model.pullRequests.open.first else { return report("Azure DevOps", "no pull request: \(model.pullRequestNotice?.text ?? "no notice")") }
        model.openPullRequest(item)
        for _ in 0..<50 where model.openPullRequestPage?.detail == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let page = model.openPullRequestPage, let detail = page.detail, let item = page.pullRequest else { return report("Azure DevOps", "no page") }
        let seen = "\(page.threads.count) threads, \(detail.issues.count) work items, \(detail.checks?.checks.count ?? 0) checks, \(detail.items.count) in the conversation"
        report("a pull request of Azure DevOps", seen == "1 threads, 1 work items, 2 checks, 3 in the conversation" ? nil : seen)
        guard name == "pr-azure-merge-sheet" else { return }
        model.uiState.pullRequestMergeMethod = nil
        model.activeSheet = .mergePullRequest(page, item)
        for _ in 0..<50 where page.mergeOptions == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(300))
    }

    nonisolated private static func azureAnswer(_ path: String, source: String) -> String {
        func person(_ id: Int, _ name: String, _ more: String = "") -> String {
            #"{"id": "00000000-0000-0000-0000-00000000000\#(id)", "displayName": "\#(name)", "uniqueName": "\#(name.lowercased())@contoso.example"\#(more)}"#
        }
        func ago(_ hours: Double) -> String { (Date.now - hours * 3600).formatted(.iso8601) }
        func list(_ items: String...) -> String { #"{"value": [\#(items.joined(separator: ","))]}"# }
        func policy(_ type: String, _ status: String, _ settings: String) -> String {
            #"{"status": "\#(status)", "startedDate": "\#(ago(3))", "completedDate": "\#(ago(2.9))", "configuration": {"isEnabled": true, "isBlocking": true, "type": {"id": "\#(type)"}, "settings": \#(settings)}}"#
        }
        let alice = person(1, "Alice"), bob = person(2, "Bob")
        let pull = """
        {"pullRequestId": 42, "status": "active", "isDraft": false, "title": "Move the design tokens to one file", "createdBy": \(alice), "creationDate": "\(ago(30))",
         "description": "The tokens were in **three** files, which made them hard to find.\\n\\nFixes #12.",
         "sourceRefName": "refs/heads/feature/design-tokens", "targetRefName": "refs/heads/main", "mergeStatus": "succeeded",
         "lastMergeSourceCommit": {"commitId": "\(source)"}, "lastMergeTargetCommit": {"commitId": "b"}, "labels": [{"name": "design", "active": true}],
         "reviewers": [\(person(3, "Carol", #", "vote": 10"#)), \(person(2, "Bob", #", "vote": 0"#)), \(person(4, "Design Team", #", "vote": 0, "isContainer": true, "isRequired": true"#))],
         "repository": {"id": "R", "name": "cairn-demo", "project": {"id": "P", "name": "Design"}}}
        """
        if path.hasSuffix("/connectionData") { return #"{"authenticatedUser": \#(bob)}"# }
        if path.hasSuffix("/pullrequests") { return list(pull) }
        if path.hasSuffix("/pullRequests/42") { return pull }
        if path.hasSuffix("/policy/evaluations") {
            return list(
                policy("0609b952-1397-4640-95ec-e00a01b2c241", "approved", #"{"displayName": "Build"}"#), policy("0609b952-1397-4640-95ec-e00a01b2c241", "running", #"{"displayName": "UI tests"}"#),
                policy("fa4e907d-c16b-4a4c-9dfa-4906e5d171dd", "queued", #"{"minimumApproverCount": 2}"#), policy("c6a1889d-b943-4856-b76f-9e46bb6b0df2", "rejected", "{}")
            )
        }
        if path.hasSuffix("/iterations") {
            return list(#"{"id": 1, "author": \#(alice), "createdDate": "\#(ago(30))", "sourceRefCommit": {"commitId": "\#(source)"}, "commits": [{"commitId": "\#(source)", "comment": "Move the tokens", "author": {"name": "Alice"}}]}"#)
        }
        if path.hasSuffix("/threads") {
            return list(
                """
                {"id": 1, "publishedDate": "\(ago(20))", "identities": {"1": \(person(3, "Carol"))},
                 "properties": {"CodeReviewThreadType": {"$value": "VoteUpdate"}, "CodeReviewVoteResult": {"$value": "10"}, "CodeReviewVotedByIdentity": {"$value": "1"}},
                 "comments": [{"id": 1, "content": "x", "commentType": "system", "author": \(person(3, "Carol")), "publishedDate": "\(ago(20))"}]}
                """,
                """
                {"id": 2, "status": "active", "publishedDate": "\(ago(5))", "properties": {},
                 "comments": [{"id": 1, "content": "Is the old file still needed?", "commentType": "text", "author": \(bob), "publishedDate": "\(ago(5))"},
                  {"id": 2, "content": "Only until the next release.", "commentType": "text", "author": \(alice), "publishedDate": "\(ago(4))"}]}
                """
            )
        }
        if path.hasSuffix("/pullRequests/42/workitems") { return list(#"{"id": "12", "url": "x"}"#) }
        if path.hasSuffix("/wit/workitems") { return list(#"{"id": 12, "fields": {"System.Title": "Design tokens are hard to find"}}"#) }
        return list()
    }
}
