import Foundation

/// Where a new pull request comes from, and which repository it goes to.
public struct PullRequestRoute: Hashable, Sendable {
    /// The local branch, nil for a remote branch.
    public let local: String?
    /// The remote with the source branch, and the name of the branch there. It is there only after a push.
    public let remote: String
    public let branch: String
    /// The push has to set the upstream.
    public let setsUpstream: Bool
    /// The remote of the target branches. Not `remote` in a fork.
    public let base: String
    public let context: GitHostingContext
    let source: GitHostingContext
    /// The target the branch was made from.
    let start: String?

    /// nil when Cairn has no pull requests for the host yet, and for the copy of someone else's pull request.
    public init?(from branch: Branch, remotes: [Remote]) {
        guard !branch.isFromPullRequest else { return nil }
        let name: String, target: PushCommand.DefaultTarget
        var start: (remote: String, branch: String)?
        if let pair = branch.remoteAndBranch {
            (name, target) = (pair.branch, .init(remote: pair.remote, remoteBranch: pair.branch, setUpstream: false))
        } else {
            let known = PushCommand.defaultTarget(for: branch, remotes: remotes)
            // Git lets a branch made from origin/main track it. A push there would go into main without a review.
            if Self.isSame(known.remoteBranch, branch.name) {
                (name, target) = (known.remoteBranch, known)
            } else {
                start = (known.remote, known.remoteBranch)
                (name, target) = (branch.name, .init(remote: known.remote, remoteBranch: branch.name, setUpstream: true))
            }
        }
        guard let remote = remotes.first(where: { $0.name == target.remote }) else { return nil }
        let ends = remote.pullRequestEnds(in: remotes)
        guard let source = ends.source.hostingContext, let base = ends.base.hostingContext, base.provider.hasPullRequests, base.fullName != nil else { return nil }
        (local, self.remote, self.branch, setsUpstream) = (branch.isLocal ? branch.name : nil, remote.name, name, target.setUpstream)
        (self.base, context, self.source, self.start) = (ends.base.name, base, source, start?.remote == ends.base.name ? start?.branch : nil)
    }

    /// `login` and `feature/login` are one branch, `login` and `main` are not.
    private static func isSame(_ remote: String, _ local: String) -> Bool {
        remote == local || remote.hasSuffix("/\(local)") || local.hasSuffix("/\(remote)")
    }

    public var isFork: Bool { context.webURL.path().lowercased() != source.webURL.path().lowercased() }
    /// In `RepoUIState`.
    var key: String { "\(remote)/\(branch)" }

    /// The branches it can go to, the most likely one first.
    public func targets(in branches: [Branch], repo: URL) async -> [String] {
        let all = branches.compactMap(\.remoteAndBranch).filter { $0.remote == base && $0.branch != "HEAD" && (isFork || $0.branch != branch) }.map(\.branch)
        var likely: [String] = []
        for case let name? in [start, await PullRequestPage.defaultBranch(of: base, in: repo)] where all.contains(name) && !likely.contains(name) { likely.append(name) }
        return likely + all.filter { !likely.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// What a new pull request would have, from the commits git knows. Nothing is fetched.
public struct PullRequestDraft: Equatable, Sendable {
    /// The state of the source branch on its remote, as of the last fetch.
    public enum Push: Equatable, Sendable {
        case none, newBranch, ahead(Int)
        /// A plain push is refused.
        case diverged(ahead: Int, behind: Int)
    }

    public let push: Push
    /// The newest first.
    public let commits: [Commit]
    public let fileCount: Int
    public let stat: DiffStat
    /// Paths of the templates in the target branch.
    public let templates: [String]
    /// The one `text` starts with.
    public let template: String?
    /// What Cairn writes, before the user changes it.
    public let text: PullRequestText

    /// Without `template`, the first one is used; "" is for none.
    public static func load(_ route: PullRequestRoute, target: String, template: String? = nil, in repo: URL) async throws -> PullRequestDraft {
        let pushed = "refs/remotes/\(route.remote)/\(route.branch)", base = "refs/remotes/\(route.base)/\(target)"
        let isPushed = try await !Git.run(["for-each-ref", "--count=1", pushed], in: repo).isEmpty
        var push = Push.none, tip = pushed
        if let local = route.local.map({ "refs/heads/\($0)" }) {
            if isPushed {
                let counts = try await Git.run(["rev-list", "--left-right", "--count", "\(local)...\(pushed)"], in: repo)
                    .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
                guard counts.count == 2 else { throw PullRequestError.notFound }
                // Only older than the remote: the pull request has what is there.
                if counts[0] > 0 { (push, tip) = (counts[1] == 0 ? .ahead(counts[0]) : .diverged(ahead: counts[0], behind: counts[1]), local) }
            } else { (push, tip) = (.newBranch, local) }
        }
        let end = tip, start = try await PullRequestChanges.mergeBase(base, end, in: repo)
        async let log = Git.run(Log.args(ref: "\(base)..\(end)"), in: repo)
        async let files = CompareRevisions.load(start: start, end: end, in: repo)
        async let numbers = Git.run(["diff", "--numstat", "-M", "-z", start, end], in: repo)
        async let found = templates(at: base, of: route.context.provider, in: repo)
        let commits = Log.parse(try await log), templates = await found
        let used = template.map { $0.isEmpty ? nil : $0 } ?? templates.first
        var body = ""
        if let used { body = (try? await Git.run(["show", "\(base):\(used)"], in: repo)) ?? "" }
        // Merges of the target into the branch say nothing about the change.
        let own = commits.filter { !$0.isMerge }
        let message = own.count == 1 ? try await Git.run(["show", "--no-show-signature", "-s", "--format=%b", own[0].sha], in: repo) : ""
        return PullRequestDraft(
            push: push, commits: commits, fileCount: try await files.count, stat: DiffStat.parse(try await numbers), templates: templates, template: used,
            text: text(branch: route.branch, commits: own, message: message, template: body, limit: route.context.provider == .azureDevOps ? 4000 : 65_536)
        )
    }

    /// `commits` has the newest first, `message` is the body of the only one.
    static func text(branch: String, commits: [Commit], message: String, template: String, limit: Int = 65_536) -> PullRequestText {
        let title = commits.count == 1 ? commits[0].subject : readable(branch)
        var list = commits.count > 1 ? commits.reversed().map { "- \($0.subject)" } : [message]
        if list.count > 100 { list = list.prefix(100) + ["- and \(list.count - 100) more"] }
        func body(_ lines: [String]) -> String {
            [template, lines.joined(separator: "\n")].map {
                $0.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        // The host refuses a longer one. What the template has stays.
        var lines = list.flatMap { $0.components(separatedBy: "\n") }, text = body(lines)
        while text.utf16.count > limit, !lines.isEmpty {
            lines.removeLast()
            text = body(lines + ["…"])
        }
        return PullRequestText(title: title, body: text)
    }

    /// `feature/login-crash` is "Login crash". The key of an issue stays: `fix/APP-12-login` is "APP-12 login".
    static func readable(_ branch: String) -> String {
        let name = branch.split(separator: "/").last.map(String.init) ?? branch
        let key = name.prefixMatch(of: /[A-Z][A-Z0-9]+-\d+/).map { String($0.output) } ?? ""
        let words = name.dropFirst(key.count).split { $0 == "-" || $0 == "_" }.joined(separator: " ")
        if !key.isEmpty { return words.isEmpty ? key : "\(key) \(words)" }
        return words.isEmpty ? branch : words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: Templates

    private static func templates(at revision: String, of provider: GitHostingProvider, in repo: URL) async -> [String] {
        let folders = ["./", ".github/", "docs/", ".github/PULL_REQUEST_TEMPLATE/", ".gitlab/merge_request_templates/", ".azuredevops/", ".gitea/"]
        let out = (try? await Git.run(["ls-tree", "-z", "--name-only", revision] + folders, in: repo)) ?? ""
        return templates(in: out.split(separator: "\0").map(String.init), of: provider)
    }

    /// The default one first. Hosts do not mind upper case.
    static func templates(in paths: [String], of provider: GitHostingProvider) -> [String] {
        let files: [String], folder: String?
        switch provider {
        case .github: (files, folder) = ([".github/pull_request_template", "pull_request_template", "docs/pull_request_template"], ".github/pull_request_template/")
        case .gitlab: (files, folder) = ([".gitlab/merge_request_templates/default"], ".gitlab/merge_request_templates/")
        case .azureDevOps: (files, folder) = ([".azuredevops/pull_request_template", "pull_request_template", "docs/pull_request_template"], nil)
        case .gitea, .codeberg: (files, folder) = ([".gitea/pull_request_template", ".github/pull_request_template", "pull_request_template"], nil)
        default: return []
        }
        let known = paths.filter { $0.lowercased().hasSuffix(".md") || $0.lowercased().hasSuffix(".txt") }
        func stem(_ path: String) -> String { (path.lowercased() as NSString).deletingPathExtension }
        let main = files.lazy.compactMap { file in known.first { stem($0) == file } }.first
        return [main].compactMap(\.self) + known.filter { path in path != main && folder.map(path.lowercased().hasPrefix) == true }.sorted()
    }
}

extension PullRequestDraft.Push {
    /// What to say about it. nil when there is nothing to push.
    public func text(_ route: PullRequestRoute) -> String? {
        func commits(_ count: Int) -> String { "\(count) \(count == 1 ? "commit" : "commits")" }
        return switch self {
        case .none: nil
        case .newBranch: "\(route.branch) is not on \(route.remote) yet."
        case .ahead(let count): "This branch has \(commits(count)) that \(count == 1 ? "is" : "are") not on \(route.remote)."
        case .diverged(let ahead, let behind):
            "This branch has \(commits(ahead)) that \(ahead == 1 ? "is" : "are") not on \(route.remote), and \(route.remote)/\(route.branch) has \(commits(behind)) that you don’t have. Pull or push it first."
        }
    }
}

/// Who and what can be put on a pull request. Empty when the account may not set them.
public struct PullRequestChoices: Equatable, Sendable {
    public var assignees: [PullRequest.User] = []
    /// Without the user: nobody reviews their own.
    public var reviewers: [PullRequest.User] = []
    public var labels: [PullRequest.Label] = []

    public init() {}
}

// MARK: - Kept text

/// What the user wrote for a pull request that is not created yet.
struct SavedPullRequestDraft: Codable, Equatable, Sendable {
    let branch: String
    let title: String
    let body: String
    let target: String
}

extension RepoUIState {
    public func pullRequestDraft(of route: PullRequestRoute) -> (text: PullRequestText, target: String)? {
        pullRequestDrafts.first { $0.branch == route.key }.map { (PullRequestText(title: $0.title, body: $0.body), $0.target) }
    }

    /// nil forgets it. Keeps the last 20.
    public mutating func setPullRequestDraft(_ text: PullRequestText?, target: String, of route: PullRequestRoute) {
        pullRequestDrafts.removeAll { $0.branch == route.key }
        if let text { pullRequestDrafts.insert(.init(branch: route.key, title: text.title, body: text.body, target: target), at: 0) }
        pullRequestDrafts = Array(pullRequestDrafts.prefix(20))
    }
}
