import Foundation

public struct BlameLine: Identifiable, Hashable, Sendable {
    public let id: Int // 1-based line number
    public var isFirstInGroup: Bool
    public var sha: String
    public let file: String
    public let author: String
    public let timestamp: TimeInterval
    public let content: String

    public var date: Date { Date(timeIntervalSince1970: timestamp) }
}

public struct BlameData: Sendable, Equatable {
    public var isBinary = false
    public var lines: [BlameLine] = []
}

/// `git blame -f -t` and its parser (C# `Commands/Blame.cs`).
public enum Blame {
    public static func args(file: String, revision: String, ignoreWhitespace: Bool = false) -> [String] {
        ["blame", "-f", "-t"] + (ignoreWhitespace ? ["-w"] : []) + [revision, "--", file]
    }

    nonisolated(unsafe) private static let format =
        /^\^?([0-9a-f]+)\s+(.*)\s+\((.*)\s+(\d+)\s+[\-\+]?\d+\s+\d+\) (.*)/

    public static func parse(_ output: String) -> BlameData {
        var data = BlameData()
        var lastSHA = ""
        var unifySHA = false
        var minSHALen = 64
        for raw in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(raw)
            if line.contains("\0") {
                return BlameData(isBinary: true, lines: [])
            }
            guard let m = line.firstMatch(of: format) else { continue }
            let sha = String(m.1)
            data.lines.append(BlameLine(
                id: data.lines.count + 1,
                isFirstInGroup: sha != lastSHA,
                sha: sha,
                file: m.2.trimmingCharacters(in: .whitespaces),
                author: String(m.3),
                timestamp: TimeInterval(m.4) ?? 0,
                content: String(m.5)
            ))
            lastSHA = sha
            // Boundary commits print one char shorter with a `^`; cut every SHA to the same length.
            if line.hasPrefix("^") {
                unifySHA = true
                minSHALen = min(minSHALen, sha.count)
            }
        }
        if unifySHA {
            for i in data.lines.indices where data.lines[i].sha.count > minSHALen {
                data.lines[i].sha = String(data.lines[i].sha.prefix(minSHALen))
            }
        }
        return data
    }

    private static let cache = AsyncLRUCache<String, BlameData>(capacity: 32)

    public static func clearCache() async {
        await cache.removeAll()
    }

    public static func load(file: String, revision: String = "HEAD", ignoreWhitespace: Bool = false,
                            in repo: URL) async throws -> BlameData {
        let key = "\(repo.path)|\(revision)|\(file)|\(ignoreWhitespace)"
        if revision != "HEAD", let cached = await cache.get(key) {
            return cached
        }
        let raw = try await Git.run(args(file: file, revision: revision, ignoreWhitespace: ignoreWhitespace), in: repo)
        try Task.checkCancellation()
        let parsed = await Task.detached(priority: .userInitiated) {
            parse(raw)
        }.value
        try Task.checkCancellation()
        if revision != "HEAD" {
            await cache.set(key, value: parsed)
        }
        return parsed
    }
}
