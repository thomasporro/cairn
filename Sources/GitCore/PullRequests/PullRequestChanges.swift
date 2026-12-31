import Foundation

extension PullRequest {
    /// What a page needs to fetch again when it differs.
    public struct ChangesKey: Hashable, Sendable {
        public let head: String
        /// The target as git fetches it. A merged pull request is in its target branch already, so that one is the commit it had before.
        let target: String
    }

    public var changesKey: ChangesKey {
        ChangesKey(head: source.sha, target: state == .open || state == .draft ? "refs/heads/\(target.name)" : target.sha)
    }
}

/// Which part of a pull request to show.
public enum PullRequestRange: Hashable, Sendable {
    case all
    case commit(String)
    /// From the commit of the user's last review.
    case sinceReview(String)
}

/// The commits of a pull request. They are fetched into refs of its own, so that no branch moves.
public struct PullRequestChanges: Equatable, Sendable {
    /// Where the source left the target. From git, not from the host.
    public let base: String
    public let head: String
    /// The newest first.
    public let commits: [Commit]
    /// The host names another commit as the last one.
    public let isOutdated: Bool

    public typealias Fetch = @Sendable (_ remote: String, _ refspecs: [String], _ allowsPrompts: Bool, _ repo: URL) async throws -> Void

    /// `refmap` is empty so that `origin/main` stays where it is.
    static func fetchArgs(remote: String, refspecs: [String]) -> [String] {
        ["fetch", "--no-tags", "--no-recurse-submodules", "--no-write-fetch-head", "--refmap=", remote] + refspecs
    }

    public static let fetch: Fetch = { remote, refspecs, allowsPrompts, repo in
        _ = try await RemoteCommand.signedIn(to: remote, allowsPrompts: allowsPrompts, in: repo) { env in
            try await Git.run(fetchArgs(remote: remote, refspecs: refspecs), in: repo, extraEnv: env)
        }
    }

    /// The remote that fetches from the repository of the pull request.
    public static func remote(of context: GitHostingContext, in remotes: [Remote]) -> Remote? {
        remotes.first {
            guard let own = $0.hostingContext else { return false }
            return own.webServer == context.webServer && own.webURL.path().lowercased() == context.webURL.path().lowercased()
        }
    }

    /// `refspec` is the provider's.
    // shortcut: the refs stay, and with them the commits of closed pull requests. Delete old ones when repositories grow from it.
    public static func load(
        _ pullRequest: PullRequest, refspec: String, remote: String, allowsPrompts: Bool, in repo: URL, fetch: Fetch = fetch
    ) async throws -> PullRequestChanges {
        let refs = "refs/cairn/pr/\(pullRequest.number)", key = pullRequest.changesKey
        var tips: [String] = []
        // The host can need a moment to move its ref after a push.
        for attempt in 0..<2 where tips.first != key.head {
            if attempt > 0 { try await Task.sleep(for: .seconds(1)) }
            try await fetch(remote, ["+\(refspec):\(refs)/head", "+\(key.target):\(refs)/base"], allowsPrompts, repo)
            tips = try await Git.run(["rev-parse", "\(refs)/head^{commit}", "\(refs)/base^{commit}"], in: repo).gitLines().map(String.init)
        }
        guard tips.count == 2 else { throw PullRequestError.notFound }
        let base = try await mergeBase(tips[1], tips[0], in: repo)
        let log = try await Git.run(Log.args(ref: "\(tips[1])..\(tips[0])"), in: repo)
        return PullRequestChanges(base: base, head: tips[0], commits: Log.parse(log), isOutdated: tips[0] != key.head)
    }

    /// Of two commits that are there.
    static func mergeBase(_ target: String, _ source: String, in repo: URL) async throws -> String {
        do {
            return try await Git.run(["merge-base", target, source], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch is GitError {
            // The only reason left, and git does not say it.
            throw PullRequestError.validation(message: "Git finds no commit that both branches share. If this is a shallow clone, fetch its whole history first.")
        }
    }

    /// The two commits to compare.
    public func ends(of range: PullRequestRange) -> (start: String, end: String) {
        switch range {
        case .all: (base, head)
        case .commit(let sha): (commits.first { $0.id == sha }?.parents.first ?? TextDiffCommand.emptyTree(for: sha), sha)
        case .sinceReview(let sha): (sha, head)
        }
    }

    /// Slow with many signed commits, because each is verified.
    public func signatures(in repo: URL) async -> [String: CommitSignatureStatus] {
        guard !commits.isEmpty, let out = try? await Git.run(
            ["log", "--no-walk", "--format=%H %G?"] + commits.map(\.id), in: repo
        ) else { return [:] }
        return Dictionary(out.gitLines().compactMap { line in
            line.last.map { (String(line.prefix { $0 != " " }), CommitSignatureStatus(gitCode: $0)) }
        }) { first, _ in first }
    }
}

/// The changed files of one part of a pull request.
public struct PullRequestFiles: Equatable, Sendable {
    public enum Viewed: Sendable { case no, yes, changedSince }

    public let start: String
    public let end: String
    public let files: [FileChange]
    public let stat: DiffStat
    /// The content of each file at `end`, by path. All zeros for a deleted one.
    public let blobs: [String: String]
    /// Files that `.gitattributes` marks as generated.
    public let generated: Set<String>

    public static func load(
        _ range: PullRequestRange, of changes: PullRequestChanges, remote: String, allowsPrompts: Bool, in repo: URL,
        fetch: PullRequestChanges.Fetch = PullRequestChanges.fetch
    ) async throws -> PullRequestFiles {
        let (start, end) = changes.ends(of: range)
        // A force-push leaves out the commit that was reviewed.
        if case .sinceReview = range, (try? await Git.run(["cat-file", "-e", "\(start)^{commit}"], in: repo)) == nil {
            try Task.checkCancellation()
            try await fetch(remote, [start], allowsPrompts, repo)
        }
        async let names = CompareRevisions.load(start: start, end: end, in: repo)
        async let numbers = Git.run(["diff", "--numstat", "-M", "-z", start, end], in: repo)
        async let raw = Git.run(["diff", "--raw", "--no-abbrev", "-M", "-z", start, end], in: repo)
        let files = try await names
        return PullRequestFiles(
            start: start, end: end, files: files, stat: DiffStat.parse(try await numbers), blobs: parseBlobs(try await raw),
            generated: await generated(files.map(\.path), at: end, in: repo)
        )
    }

    /// `:mode mode old new status`, then one path (two for renames and copies).
    static func parseBlobs(_ output: String) -> [String: String] {
        var tokens = output.split(separator: "\0").makeIterator(), blobs: [String: String] = [:]
        while let fields = tokens.next()?.split(separator: " "), fields.count == 5, var path = tokens.next() {
            if fields[4].first == "R" || fields[4].first == "C" { path = tokens.next() ?? path }
            blobs[String(path)] = String(fields[3])
        }
        return blobs
    }

    /// Empty with a git older than 2.40, which reads the attributes only from the files on disk.
    private static func generated(_ paths: [String], at revision: String, in repo: URL) async -> Set<String> {
        guard !paths.isEmpty, let out = try? await Git.run(
            ["check-attr", "--source=\(revision)", "--stdin", "-z", "linguist-generated"], in: repo, input: paths.map { "\($0)\0" }.joined()
        ) else { return [] }
        let fields = out.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        return Set(stride(from: 0, to: fields.count - 2, by: 3).filter { ["set", "true"].contains(fields[$0 + 2]) }.map { fields[$0] })
    }

    /// `seen` has the content the user has looked at, by path.
    public func viewed(_ path: String, in seen: [String: String]) -> Viewed {
        guard let blob = seen[path] else { return .no }
        return blob == blobs[path] ? .yes : .changedSince
    }
}

/// The files of one pull request the user has looked at.
struct ViewedFiles: Codable, Equatable, Sendable {
    let pullRequest: String
    /// Their content then, by path.
    var blobs: [String: String]
}

extension RepoUIState {
    public static func viewedKey(_ number: Int, on context: GitHostingContext) -> String { "\(context.webURL.absoluteString.lowercased())#\(number)" }

    public func viewedFiles(of pullRequest: String) -> [String: String] { viewedFiles.first { $0.pullRequest == pullRequest }?.blobs ?? [:] }

    /// nil takes the mark away. Keeps the last 50 pull requests.
    public mutating func setViewed(_ path: String, _ blob: String?, of pullRequest: String) {
        var entry = viewedFiles.first { $0.pullRequest == pullRequest } ?? ViewedFiles(pullRequest: pullRequest, blobs: [:])
        entry.blobs[path] = blob
        viewedFiles.removeAll { $0.pullRequest == pullRequest }
        if !entry.blobs.isEmpty { viewedFiles.insert(entry, at: 0) }
        viewedFiles = Array(viewedFiles.prefix(50))
    }
}
