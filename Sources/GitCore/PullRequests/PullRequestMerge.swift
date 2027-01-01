import Foundation

/// What the target branch asks for before a merge.
public struct PullRequestMergeRules: Hashable, Sendable {
    public let approvals: Int
    /// Names of checks that must pass.
    public let checks: [String]
    public let conversations: Bool
}

/// The title and message of the commit a merge makes.
public struct PullRequestMergeText: Hashable, Sendable {
    public var title: String
    public var message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}

/// Why a pull request cannot be merged now.
public struct PullRequestBlocker: Hashable, Sendable {
    public enum Kind: Sendable {
        case permission, queue, newCommits, draft, conflicts, unknown
        case behind, changesRequested, approvals, failingChecks, pendingChecks, conversations, rule
    }
    public let kind: Kind
    public let text: String

    /// A rule of the target branch: it can be met later, and someone may be allowed to skip it. The others stop every merge.
    public var isRule: Bool {
        switch kind {
        case .permission, .queue, .newCommits, .draft, .conflicts, .unknown: false
        case .behind, .changesRequested, .approvals, .failingChecks, .pendingChecks, .conversations, .rule: true
        }
    }
}

extension PullRequestMergeOptions {
    /// `sha` is the commit the user wants to merge.
    public func blockers(_ detail: PullRequestDetail, sha: String) -> [PullRequestBlocker] {
        let target = detail.pullRequest.target.name
        var found: [PullRequestBlocker] = []
        func add(_ kind: PullRequestBlocker.Kind, _ text: String) { found.append(PullRequestBlocker(kind: kind, text: text)) }

        if !canMerge { add(.permission, "Your account may not merge in this repository.") }
        if usesQueue { add(.queue, "\(target) has a merge queue. Add the pull request to it in the browser.") }
        if head != sha { add(.newCommits, "New commits were pushed, review them first.") }
        if detail.pullRequest.state == .draft { add(.draft, "It is still a draft.") }
        switch state {
        case .clean: return found
        case .conflicts: add(.conflicts, "This branch has conflicts with \(target). Merge \(target) into it, solve them and push.")
        case .unknown: add(.unknown, "The host is still checking if it can be merged.")
        case .behind: add(.behind, "The branch does not have the latest commits of \(target).")
        case .blocked: break
        }
        guard state == .blocked || state == .behind else { return found }
        if let unmet { return found + (unmet.isEmpty ? [PullRequestBlocker(kind: .rule, text: "A rule of \(target) does not allow it yet.")] : unmet) }

        if reviewDecision == .changesRequested { add(.changesRequested, "A reviewer requested changes.") }
        if reviewDecision == .reviewRequired {
            let left = (rules?.approvals ?? 0) - detail.reviewers.count { $0.review == .approved }
            add(.approvals, left > 0 ? "Needs \(left) more \(left == 1 ? "approval" : "approvals")." : "Needs an approval from a required reviewer.")
        }
        // Without the rules every check may be a required one.
        let checks = (detail.checks?.checks ?? []).filter { rules?.checks.contains($0.name) ?? true }
        let failing = checks.filter { $0.state == .failing }.map(\.name)
        let missing = (rules?.checks ?? []).filter { name in detail.checks?.isComplete == true && !checks.contains { $0.name == name } }
        let pending = checks.filter { $0.state == .pending }.map(\.name) + missing
        if !failing.isEmpty { add(.failingChecks, "Failed: \(Self.list(failing))") }
        if !pending.isEmpty { add(.pendingChecks, "Not finished: \(Self.list(pending))") }
        let open = detail.items.count { if case .thread(let thread) = $0 { !thread.isResolved } else { false } }
        if rules?.conversations == true, open > 0 { add(.conversations, "\(open) \(open == 1 ? "conversation is" : "conversations are") not resolved.") }
        if found.isEmpty { add(.rule, "A rule of \(target) does not allow it yet.") }
        return found
    }

    static func list(_ names: [String]) -> String {
        names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
    }

    /// The one used last, when the repository still allows it.
    public func method(last: String?) -> PullRequestMergeMethod? {
        [last.flatMap(PullRequestMergeMethod.init), preferred].compactMap { $0 }.first(where: methods.contains) ?? methods.first
    }
}

extension PullRequestMergeMethod {
    /// A rebase keeps the commits, so it has no text of its own.
    public var hasText: Bool { self != .rebase }
}

extension PullRequest {
    /// With the fork, whose branch can have the same name as the target.
    public var sourceName: String { isFromFork ? "\(source.repository.map { "\($0):" } ?? "")\(source.name)" : source.name }

    /// The local branch of a merged pull request when nothing in it would be lost. After a squash git itself calls it not merged.
    public func leftoverBranch(in branches: [GitCore.Branch], remote: String) -> GitCore.Branch? {
        guard !isFromFork else { return nil }
        return branches.first {
            $0.isLocal && !$0.isCurrent && $0.head == source.sha && $0.upstreamRemoteAndBranch.map { $0.remote == remote && $0.branch == source.name } == true
        }
    }

    /// The local branch that follows the target, when it can take the merge without a merge of its own.
    public func targetBranch(in branches: [GitCore.Branch], remote: String) -> GitCore.Branch? {
        let all = branches.filter { $0.isLocal && $0.upstreamRemoteAndBranch.map { $0.remote == remote && $0.branch == target.name } == true }
        return all.first(where: \.isCurrent) ?? all.first { $0.ahead == 0 }
    }
}
