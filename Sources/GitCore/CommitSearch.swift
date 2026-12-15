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

    public static func clearCache() async {
        await cache.removeAll()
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
            let result = Log.parse(out)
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
        let parsed = await Task.detached(priority: .userInitiated) {
            Log.parse(out)
        }.value
        try Task.checkCancellation()
        await cache.set(key, value: parsed)
        return parsed
    }
}
