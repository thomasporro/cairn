import Foundation

public struct Commit: Identifiable, Hashable, Sendable {
    public let sha: String
    public let parents: [String]
    public let refs: [String]
    public let author: String
    public let email: String
    public let date: Date
    public let subject: String
    public let isCurrentHead: Bool
    public var isMerged: Bool

    public var id: String { sha }
    public var shortSHA: String { String(sha.prefix(10)) }
    public var isMerge: Bool { parents.count > 1 }

    public init(
        sha: String,
        parents: [String],
        refs: [String],
        author: String,
        email: String,
        date: Date,
        subject: String,
        isCurrentHead: Bool = false,
        isMerged: Bool? = nil
    ) {
        self.sha = sha
        self.parents = parents
        self.refs = refs
        self.author = author
        self.email = email
        self.date = date
        self.subject = subject
        self.isCurrentHead = isCurrentHead
        self.isMerged = isMerged ?? isCurrentHead
    }
}

public struct Branch: Identifiable, Hashable, Sendable {
    public let ref: String
    public let name: String
    public let isRemote: Bool
    public let isCurrent: Bool
    public let upstream: String
    public let ahead: Int
    public let behind: Int
    public let isUpstreamGone: Bool
    public let head: String
    public var id: String { ref }
    public var isLocal: Bool { !isRemote }
    /// True when this is a local branch with no configured upstream tracking branch.
    public var isUnpushed: Bool { isLocal && upstream.isEmpty && !isUpstreamGone }

    /// For remote branches like `origin/main`, returns `("origin", "main")`.
    public var remoteAndBranch: (remote: String, branch: String)? {
        guard isRemote, let slash = name.firstIndex(of: "/") else { return nil }
        return (String(name[..<slash]), String(name[name.index(after: slash)...]))
    }

    /// Upstream remote and branch name if `upstream` is `refs/remotes/<remote>/<branch>`.
    public var upstreamRemoteAndBranch: (remote: String, branch: String)? {
        guard upstream.hasPrefix("refs/remotes/") else { return nil }
        let rest = String(upstream.dropFirst(13))
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
    }

    public init(
        ref: String,
        name: String,
        isRemote: Bool,
        isCurrent: Bool = false,
        upstream: String = "",
        ahead: Int = 0,
        behind: Int = 0,
        isUpstreamGone: Bool = false,
        head: String = ""
    ) {
        self.ref = ref
        self.name = name
        self.isRemote = isRemote
        self.isCurrent = isCurrent
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.isUpstreamGone = isUpstreamGone
        self.head = head
    }
}

public struct Remote: Identifiable, Hashable, Sendable {
    public let name: String
    public let url: String
    public let pushURL: String?
    /// Turned off in the remote's menu: only fetched when the user asks.
    public var skipsBackgroundFetch = false
    public var id: String { name }

    public init(name: String, url: String, pushURL: String? = nil) {
        self.name = name
        self.url = url
        self.pushURL = pushURL
    }

    /// Browser-openable web URL for this remote, supporting GitHub, GitLab, Azure DevOps,
    /// Bitbucket, Codeberg, Gitea/Forgejo, Gitee, SourceHut, and AWS CodeCommit.
    public var visitURL: URL? {
        GitHostingService.visitURL(for: url)
    }

    /// Detected Git hosting provider and repository coordinates for this remote.
    public var hostingContext: GitHostingContext? {
        GitHostingService.hostingContext(for: url)
    }

    /// Pull/merge request creation URL for `branch`.
    public func createPullRequestURL(branch: String) -> URL? {
        GitHostingService.createPullRequestURL(for: url, branch: branch)
    }

    /// Browser URL for a specific commit SHA on this remote's hosting service.
    public func commitURL(sha: String) -> URL? {
        GitHostingService.commitURL(for: url, sha: sha)
    }
}

public struct FileChange: Identifiable, Hashable, Sendable {
    public let status: String
    public let path: String
    public let originalPath: String
    public var id: String { path }

    public init(status: String, path: String, originalPath: String = "") {
        self.status = status
        self.path = path
        self.originalPath = originalPath
    }
}

/// `git log`, mirrors src/Commands/QueryCommits.cs.
public enum Log {
    static let format = "%H%x00%P%x00%D%x00%aN%x00%aE%x00%at%x00%s"

    /// `ref` nil means every local branch, remote branch and tag (or active `filters`);
    /// with `options.focusOnCurrentBranch`, `HEAD` and `upstream` only.
    public static func args(
        ref: String?,
        filters: [HistoryFilter] = [],
        options: HistoryOptions = HistoryOptions(),
        upstream: String? = nil,
        isInProgress: Bool = false,
        limit: Int = 2000,
        skip: Int = 0
    ) -> [String] {
        let refArgs: [String]
        if let ref {
            refArgs = [ref]
        } else if options.focusOnCurrentBranch {
            refArgs = ["HEAD"] + (upstream.map { [$0] } ?? [])
        } else {
            refArgs = HistoryFilter.buildLogRefArgs(filters: filters, isInProgress: isInProgress)
        }
        var result = ["log", "--no-show-signature", "--decorate=full"] + options.logArgs + ["-n", "\(limit)"]
        if skip > 0 {
            result.append("--skip=\(skip)")
        }
        result.append("--format=\(format)")
        // A saved filter may name a deleted branch, and HEAD has no commit in a new repository.
        result.append("--ignore-missing")
        result.append(contentsOf: refArgs)
        result.append("--")
        return result
    }

    public static func parse(_ output: String) -> [Commit] {
        guard !output.isEmpty else { return [] }
        var commits: [Commit] = []
        commits.reserveCapacity(min(output.utf8.count / 110 + 1, 65_536))

        let utf8 = output.utf8
        var lineStart = utf8.startIndex
        let end = utf8.endIndex

        while lineStart < end {
            let lineEnd = utf8[lineStart..<end].firstIndex(of: 0x0A) ?? end
            if lineStart < lineEnd {
                // Walk the 6 NUL delimiters directly without allocating an intermediate [Substring].
                let s0 = lineStart
                if let e0 = utf8[s0..<lineEnd].firstIndex(of: 0),
                   let e1 = utf8[utf8.index(after: e0)..<lineEnd].firstIndex(of: 0),
                   let e2 = utf8[utf8.index(after: e1)..<lineEnd].firstIndex(of: 0),
                   let e3 = utf8[utf8.index(after: e2)..<lineEnd].firstIndex(of: 0),
                   let e4 = utf8[utf8.index(after: e3)..<lineEnd].firstIndex(of: 0),
                   let e5 = utf8[utf8.index(after: e4)..<lineEnd].firstIndex(of: 0)
                {
                    let s1 = utf8.index(after: e0)
                    let s2 = utf8.index(after: e1)
                    let s3 = utf8.index(after: e2)
                    let s4 = utf8.index(after: e3)
                    let s5 = utf8.index(after: e4)
                    let s6 = utf8.index(after: e5)

                    if let time = TimeInterval(output[s5..<e5]) {
                        let sha = String(output[s0..<e0])
                        let parents: [String]
                        if s1 == e1 {
                            parents = []
                        } else {
                            parents = output[s1..<e1].split(separator: " ").map(String.init)
                        }

                        let refs: [String]
                        let isHead: Bool
                        if s2 == e2 {
                            refs = []
                            isHead = false
                        } else {
                            let decorations = output[s2..<e2]
                            refs = parseRefs(decorations)
                            isHead = hasHeadDecoration(decorations)
                        }

                        commits.append(Commit(
                            sha: sha,
                            parents: parents,
                            refs: refs,
                            author: String(output[s3..<e3]),
                            email: String(output[s4..<e4]),
                            date: Date(timeIntervalSince1970: time),
                            subject: String(output[s6..<lineEnd]),
                            isCurrentHead: isHead
                        ))
                    }
                }
            }
            lineStart = lineEnd < end ? utf8.index(after: lineEnd) : end
        }
        return markMerged(commits)
    }

    /// Propagates `isMerged` from `HEAD` (or the first commit matching `extraHeadAncestors` when `HEAD`
    /// is outside the loaded slice) down through parent commits, mirroring SourceGit's
    /// `QueryCommits` + `Repository.cs`.
    public static func markMerged(
        _ commits: [Commit],
        extraHeadAncestors: Set<String> = []
    ) -> [Commit] {
        guard !commits.isEmpty else { return commits }

        var merged = Set<String>()
        var foundHead = commits.contains(where: { $0.isCurrentHead || $0.isMerged })
        var result: [Commit] = []
        result.reserveCapacity(commits.count)

        for commit in commits {
            var isMerged = commit.isCurrentHead || commit.isMerged
            if !foundHead && !isMerged && extraHeadAncestors.contains(commit.sha) {
                isMerged = true
                foundHead = true
            }
            if merged.remove(commit.sha) != nil {
                isMerged = true
            }
            if isMerged {
                for parent in commit.parents {
                    merged.insert(parent)
                }
            }
            if isMerged == commit.isMerged {
                result.append(commit)
            } else {
                result.append(Commit(
                    sha: commit.sha,
                    parents: commit.parents,
                    refs: commit.refs,
                    author: commit.author,
                    email: commit.email,
                    date: commit.date,
                    subject: commit.subject,
                    isCurrentHead: commit.isCurrentHead,
                    isMerged: isMerged
                ))
            }
        }
        return result
    }

    /// Args for querying commit SHAs reachable from `HEAD` since `sinceTimestamp`
    /// (mirrors SourceGit's `Commands/QueryCurrentBranchCommitHashes.cs`).
    public static func currentBranchHashesArgs(sinceTimestamp: Int) -> [String] {
        ["log", "--since=@\(sinceTimestamp)", "--format=%H"]
    }

    static func hasHeadDecoration<S: StringProtocol>(_ decorations: S) -> Bool {
        for raw in decorations.split(separator: ",") {
            var sub = raw[...]
            while let first = sub.first, first == " " || first == "\t" { sub = sub.dropFirst() }
            while let last = sub.last, last == " " || last == "\t" { sub = sub.dropLast() }
            if sub == "HEAD" || sub.hasPrefix("HEAD -> ") {
                return true
            }
        }
        return false
    }

    static func parseRefs<S: StringProtocol>(_ decorations: S) -> [String] {
        decorations.split(separator: ", ").compactMap { raw in
            var ref = raw[...]
            if ref.hasPrefix("HEAD -> ") { ref = ref.dropFirst(8) }
            if ref == "HEAD" || ref.hasSuffix("/HEAD") { return nil }
            for prefix in ["tag: refs/tags/", "refs/heads/", "refs/remotes/"] where ref.hasPrefix(prefix) {
                return String(ref.dropFirst(prefix.count))
            }
            return String(ref)
        }
    }
}

public enum Refs {
    public static let args = ["for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes"]

    public static func parse(_ output: String) -> [Branch] {
        output.split(separator: "\n").compactMap { line in
            let ref = String(line)
            if ref.hasPrefix("refs/heads/") {
                return Branch(ref: ref, name: String(ref.dropFirst(11)), isRemote: false)
            }
            if ref.hasPrefix("refs/remotes/"), !ref.hasSuffix("/HEAD") {
                return Branch(ref: ref, name: String(ref.dropFirst(13)), isRemote: true)
            }
            return nil
        }
    }
}

/// Branch query with current marker, upstream, and ahead/behind counts.
public enum Branches {
    public static let args = [
        "for-each-ref",
        "--format=%(refname)%00%(HEAD)%00%(upstream)%00%(upstream:track)%00%(objectname)",
        "refs/heads",
        "refs/remotes",
    ]

    public static func parse(_ output: String) -> [Branch] {
        output.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let parts = rawLine.split(separator: "\0", omittingEmptySubsequences: false)
            guard parts.count >= 4 else { return nil }
            let ref = String(parts[0])
            let isCurrent = parts[1] == "*"
            let upstream = String(parts[2])
            let track = String(parts[3])
            let head = parts.count >= 5 ? String(parts[4]) : ""
            let (ahead, behind, gone) = parseTrack(track)

            if ref.hasPrefix("refs/heads/") {
                return Branch(
                    ref: ref,
                    name: String(ref.dropFirst(11)),
                    isRemote: false,
                    isCurrent: isCurrent,
                    upstream: upstream,
                    ahead: ahead,
                    behind: behind,
                    isUpstreamGone: gone,
                    head: head
                )
            }
            if ref.hasPrefix("refs/remotes/"), !ref.hasSuffix("/HEAD") {
                return Branch(
                    ref: ref,
                    name: String(ref.dropFirst(13)),
                    isRemote: true,
                    head: head
                )
            }
            return nil
        }
    }

    /// Parses git `%(upstream:track)` such as `[ahead 2]`, `[behind 1]`, `[ahead 2, behind 3]`, `[gone]`.
    public static func parseTrack(_ track: String) -> (ahead: Int, behind: Int, gone: Bool) {
        let trimmed = track.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t"))
        guard !trimmed.isEmpty else { return (0, 0, false) }
        var ahead = 0
        var behind = 0
        var gone = false
        for part in trimmed.split(separator: ",") {
            let token = part.trimmingCharacters(in: .whitespaces)
            if token == "gone" {
                gone = true
            } else if token.hasPrefix("ahead "), let n = Int(token.dropFirst(6)) {
                ahead = n
            } else if token.hasPrefix("behind "), let n = Int(token.dropFirst(7)) {
                behind = n
            }
        }
        return (ahead, behind, gone)
    }
}

/// Remote list query (`git remote -v`).
public enum Remotes {
    public static let args = ["remote", "-v"]

    public static func parse(_ output: String) -> [Remote] {
        var fetchURLs: [String: String] = [:]
        var pushURLs: [String: String] = [:]
        var names = Set<String>()

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0])
            let rest = String(parts[1])
            if rest.hasSuffix(" (fetch)") {
                names.insert(name)
                fetchURLs[name] = String(rest.dropLast(8))
            } else if rest.hasSuffix(" (push)") {
                names.insert(name)
                pushURLs[name] = String(rest.dropLast(7))
            }
        }

        return names.sorted().compactMap { name in
            guard let url = fetchURLs[name] ?? pushURLs[name] else { return nil }
            let push = pushURLs[name] == url ? nil : pushURLs[name]
            return Remote(name: name, url: url, pushURL: push)
        }
    }
}

/// Files changed by a commit, against its first parent.
public enum Diff {
    public static func args(for commit: Commit) -> [String] {
        if let parent = commit.parents.first {
            return ["diff", "--name-status", "-M", "-z", parent, commit.sha, "--"]
        }
        return ["diff-tree", "-r", "--root", "--no-commit-id", "--name-status", "-M", "-z", commit.sha]
    }

    /// Parses `--name-status -z`: status, then one path (two for renames/copies).
    public static func parse(_ output: String) -> [FileChange] {
        var tokens = output.split(separator: "\0").makeIterator()
        var result: [FileChange] = []
        while let status = tokens.next(), var path = tokens.next() {
            var originalPath = ""
            if status.first == "R" || status.first == "C" {
                originalPath = String(path)
                path = tokens.next() ?? path
            }
            result.append(FileChange(status: String(status.prefix(1)), path: String(path), originalPath: originalPath))
        }
        return result
    }
}
