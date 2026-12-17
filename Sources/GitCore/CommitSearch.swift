import Foundation

/// Commit search modes matching `Models/CommitSearchMethod.cs` & `Commands/QueryCommits.cs`.
public enum CommitSearchMode: String, CaseIterable, Identifiable, Sendable {
    case message
    case author
    case sha
    case path
    case content

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .message: "Message"
        case .author: "Author"
        case .sha: "SHA"
        case .path: "File Path"
        case .content: "Content"
        }
    }
}

/// One completion for an author or file path search.
public struct CommitSearchSuggestion: Identifiable, Hashable, Sendable {
    public let text: String
    /// The author's email; empty for a path.
    public let detail: String
    /// What the search field gets. Name and email together tell two people with one name apart.
    public var query: String { detail.isEmpty ? text : "\(text) <\(detail)>" }
    public var id: String { query }

    public init(text: String, detail: String = "") {
        self.text = text
        self.detail = detail
    }
}

public enum CommitSearch {
    public static func args(
        query: String,
        mode: CommitSearchMode,
        onlyCurrentBranch: Bool,
        caseSensitive: Bool = false,
        useRegex: Bool = false
    ) -> [String] {
        var args = [
            "log",
            "-1000",
            "--date-order",
            "--no-show-signature",
            "--decorate=full",
            "--format=\(Log.format)",
        ]

        if !onlyCurrentBranch {
            args.append(contentsOf: ["--branches", "--remotes"])
        }

        switch mode {
        case .author:
            if !caseSensitive { args.append("-i") }
            if useRegex { args.append("--extended-regexp") } else { args.append("--fixed-strings") }
            args.append("--author=\(query)")
        case .message:
            if useRegex {
                args.append("--extended-regexp")
                args.append("--grep=\(query)")
            } else {
                args.append("--fixed-strings")
                let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
                if words.isEmpty {
                    args.append("--grep=\(query)")
                } else {
                    for word in words {
                        args.append("--grep=\(word)")
                    }
                    args.append("--all-match")
                }
            }
            if !caseSensitive { args.append("-i") }
        case .path:
            args.append("--")
            args.append(query)
        case .content:
            if !caseSensitive { args.append("-i") }
            if useRegex {
                args.append("--extended-regexp")
            }
            args.append("-G\(query)")
        case .sha:
            return CommitDetailCommand.singleCommitArgs(for: query)
        }

        return args
    }

    private static let cache = AsyncLRUCache<String, [Commit]>(capacity: 32)

    /// Every author or every path of one repository, keyed by mode and repository.
    private static let candidates = AsyncLRUCache<String, [CommitSearchSuggestion]>(capacity: 4)

    public static func clearCache() async {
        await cache.removeAll()
        await candidates.removeAll()
    }

    public static func search(
        query: String,
        mode: CommitSearchMode,
        onlyCurrentBranch: Bool,
        caseSensitive: Bool = false,
        useRegex: Bool = false,
        in repo: URL
    ) async throws -> [Commit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let key = "\(repo.path)|\(mode.rawValue)|\(onlyCurrentBranch)|\(caseSensitive)|\(useRegex)|\(trimmed)"
        if let cached = await cache.get(key) {
            return cached
        }

        if mode == .sha {
            // Mirror SourceGit `IsCommitSHA.cs` + `QuerySingleCommit.cs`:
            // verify the object is a commit, then parse a single `git show` with `Log.parse`
            // so `isCurrentHead` and refs are populated accurately in one show invocation.
            let objType = (try? await Git.run(["cat-file", "-t", trimmed], in: repo))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard objType == "commit" else {
                return []
            }
            guard let out = try? await Git.run(
                ["show", "--no-show-signature", "--decorate=full", "--format=\(Log.format)", "-s", "\(trimmed)^{commit}"],
                in: repo
            ) else {
                return []
            }
            var result = Log.parse(out)
            // `Log.parse` only marks HEAD itself.
            if let sha = result.first?.sha, !result[0].isMerged {
                result[0].isMerged = (try? await Git.run(["merge-base", "--is-ancestor", sha, "HEAD"], in: repo)) != nil
            }
            await cache.set(key, value: result)
            return result
        }

        let out = try await Git.run(
            args(
                query: trimmed,
                mode: mode,
                onlyCurrentBranch: onlyCurrentBranch,
                caseSensitive: caseSensitive,
                useRegex: useRegex
            ),
            in: repo
        )
        try Task.checkCancellation()
        var parsed = await Task.detached(priority: .userInitiated) {
            Log.parse(out)
        }.value
        if onlyCurrentBranch {
            for i in parsed.indices { parsed[i].isMerged = true }
        } else if let oldest = parsed.map(\.date).min() {
            let hashes = try? await Git.run(
                Log.currentBranchHashesArgs(sinceTimestamp: Int(oldest.timeIntervalSince1970)), in: repo
            )
            let onBranch = Set((hashes ?? "").split(whereSeparator: \.isNewline))
            for i in parsed.indices { parsed[i].isMerged = onBranch.contains(parsed[i].sha[...]) }
        }
        try Task.checkCancellation()
        await cache.set(key, value: parsed)
        return parsed
    }

    /// Completions for `query`, like `SearchCommitContext.UpdateSuggestions`: authors from 2 characters on,
    /// paths in `HEAD` from 3. Other modes have none.
    public static func suggestions(
        for query: String,
        mode: CommitSearchMode,
        limit: Int = 100,
        in repo: URL
    ) async -> [CommitSearchSuggestion] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .author where query.count >= 2:
            return matchAuthors(await allCandidates(mode, in: repo), query: query, limit: limit)
        case .path where query.count >= 3:
            let paths = await allCandidates(mode, in: repo).map(\.text)
            return RevisionFiles.filterPaths(paths, query: query, limit: limit + 1)
                .filter { $0.path != query }
                .prefix(limit)
                .map { CommitSearchSuggestion(text: $0.path) }
        default:
            return []
        }
    }

    static func matchAuthors(_ authors: [CommitSearchSuggestion], query: String, limit: Int) -> [CommitSearchSuggestion] {
        let matches = authors.lazy.filter {
            $0.text.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query)
        }
        return Array(matches.prefix(limit))
    }

    /// Same limit as `QueryAuthors.cs`; the most recent authors come first.
    static let authorArgs = ["log", "-100000", "--all", "--format=%aN%x00%aE"]

    static func parseAuthors(_ output: String) -> [CommitSearchSuggestion] {
        var seen = Set<Substring>()
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            guard seen.insert(line).inserted else { return nil }
            let parts = line.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !(parts[0].isEmpty && parts[1].isEmpty) else { return nil }
            return parts[0].isEmpty
                ? CommitSearchSuggestion(text: parts[1])
                : CommitSearchSuggestion(text: parts[0], detail: parts[1])
        }
    }

    private static func allCandidates(_ mode: CommitSearchMode, in repo: URL) async -> [CommitSearchSuggestion] {
        let key = "\(mode.rawValue)|\(repo.path)"
        if let cached = await candidates.get(key) { return cached }
        let loaded: [CommitSearchSuggestion]?
        if mode == .author {
            loaded = (try? await Git.run(authorArgs, in: repo)).map(parseAuthors)
        } else {
            loaded = (try? await RevisionFiles.allFilePaths(revision: "HEAD", in: repo))?
                .map { CommitSearchSuggestion(text: $0) }
        }
        // A run cancelled by the next key press must not be remembered as "nothing found".
        guard let loaded else { return [] }
        await candidates.set(key, value: loaded)
        return loaded
    }
}
