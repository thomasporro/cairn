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
                for word in words where !word.isEmpty {
                    args.append("--grep=\(word)")
                }
                args.append("--all-match")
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
            guard let details = try? await CommitDetailCommand.load(sha: trimmed, in: repo) else {
                return []
            }
            let result = [Commit(
                sha: details.sha,
                parents: details.parents,
                refs: details.refs,
                author: details.authorName,
                email: details.authorEmail,
                date: details.authorDate,
                subject: details.subject,
                isCurrentHead: false
            )]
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
