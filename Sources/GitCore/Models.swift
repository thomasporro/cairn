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
        isCurrentHead: Bool = false
    ) {
        self.sha = sha
        self.parents = parents
        self.refs = refs
        self.author = author
        self.email = email
        self.date = date
        self.subject = subject
        self.isCurrentHead = isCurrentHead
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
    public var id: String { ref }
    public var isLocal: Bool { !isRemote }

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
        isUpstreamGone: Bool = false
    ) {
        self.ref = ref
        self.name = name
        self.isRemote = isRemote
        self.isCurrent = isCurrent
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.isUpstreamGone = isUpstreamGone
    }
}

public struct Remote: Identifiable, Hashable, Sendable {
    public let name: String
    public let url: String
    public let pushURL: String?
    public var id: String { name }

    public init(name: String, url: String, pushURL: String? = nil) {
        self.name = name
        self.url = url
        self.pushURL = pushURL
    }

    /// Browser-openable web URL for this remote, mirroring C# `Models/Remote.cs` `TryGetVisitURL`.
    public var visitURL: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            let noGit = trimmed.hasSuffix(".git") ? String(trimmed.dropLast(4)) : trimmed
            guard var comps = URLComponents(string: noGit) else { return nil }
            comps.user = nil
            comps.password = nil
            if comps.port == 80 || comps.port == 443 { comps.port = nil }
            return comps.url
        }

        // scp-style: git@host:owner/repo(.git)
        if let at = trimmed.firstIndex(of: "@"),
           let colon = trimmed[at...].firstIndex(of: ":"),
           !trimmed.contains("://")
        {
            var host = String(trimmed[trimmed.index(after: at)..<colon])
            var path = String(trimmed[trimmed.index(after: colon)...])
            if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
            guard !host.isEmpty, !path.isEmpty else { return nil }
            if host == "ssh.bitbucket.org" { host = "bitbucket.org" }
            return URL(string: "https://\(host)/\(path)")
        }

        // ssh://git@host/owner/repo(.git)
        if trimmed.hasPrefix("ssh://"), var comps = URLComponents(string: trimmed) {
            var host = comps.host ?? ""
            var path = comps.path
            if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
            guard !host.isEmpty, !path.isEmpty else { return nil }
            if host == "ssh.bitbucket.org" { host = "bitbucket.org" }
            comps.scheme = "https"
            comps.user = nil
            comps.password = nil
            comps.port = nil
            comps.host = host
            comps.path = path
            return comps.url
        }

        return nil
    }

    /// Pull/merge request creation URL for `branch`, mirroring C# `Models/Remote.cs` `TryGetCreatePullRequestURL`.
    public func createPullRequestURL(branch: String) -> URL? {
        guard let base = visitURL, let host = base.host?.lowercased() else { return nil }
        let baseStr = base.absoluteString
        let encoded = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
        if host.contains("github.com") {
            return URL(string: "\(baseStr)/compare/\(encoded)?expand=1")
        }
        if host.contains("gitlab") {
            let queryEncoded = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
            return URL(string: "\(baseStr)/-/merge_requests/new?merge_request%5Bsource_branch%5D=\(queryEncoded)")
        }
        if host == "gitee.com" {
            return URL(string: "\(baseStr)/pulls/new?source=\(encoded)")
        }
        if host == "bitbucket.org" {
            return URL(string: "\(baseStr)/pull-requests/new?source=\(encoded)")
        }
        if host == "gitea.org" {
            return URL(string: "\(baseStr)/compare/\(encoded)")
        }
        if host.contains("azure.com") || host.contains("visualstudio.com") {
            return URL(string: "\(baseStr)/pullrequestcreate?sourceRef=\(encoded)")
        }
        return nil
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

    /// `ref` nil means every local branch, remote branch and tag (or active `filters`).
    public static func args(
        ref: String?,
        filters: [HistoryFilter] = [],
        isInProgress: Bool = false,
        limit: Int = 2000,
        skip: Int = 0
    ) -> [String] {
        let refArgs: [String]
        if let ref {
            refArgs = [ref]
        } else {
            refArgs = HistoryFilter.buildLogRefArgs(filters: filters, isInProgress: isInProgress)
        }
        var result = ["log", "--no-show-signature", "--decorate=full", "--date-order", "-n", "\(limit)"]
        if skip > 0 {
            result.append("--skip=\(skip)")
        }
        result.append("--format=\(format)")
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
        return commits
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
        "--format=%(refname)%00%(HEAD)%00%(upstream)%00%(upstream:track)",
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
                    isUpstreamGone: gone
                )
            }
            if ref.hasPrefix("refs/remotes/"), !ref.hasSuffix("/HEAD") {
                return Branch(
                    ref: ref,
                    name: String(ref.dropFirst(13)),
                    isRemote: true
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
