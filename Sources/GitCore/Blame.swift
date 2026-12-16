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

    /// `file` is the blamed path; it settles where the name ends when it contains ` (`.
    public static func parse(_ output: String, file: String = "") -> BlameData {
        let bytes = Array(output.utf8)
        if bytes.contains(0) {
            return BlameData(isBinary: true, lines: [])
        }
        let hint = Array(file.utf8)
        var data = BlameData()
        var lastSHA = ""
        var unifySHA = false
        var minSHALen = 64
        for line in bytes.split(separator: 0x0A) {
            guard var parsed = parseLine(line.last == 0x0D ? line.dropLast() : line, id: data.lines.count + 1, file: hint)
            else { continue }
            parsed.isFirstInGroup = parsed.sha != lastSHA
            lastSHA = parsed.sha
            data.lines.append(parsed)
            // Boundary commits print one char shorter with a `^`; cut every SHA to the same length.
            if line.first == UInt8(ascii: "^") {
                unifySHA = true
                minSHALen = min(minSHALen, lastSHA.count)
            }
        }
        if unifySHA {
            for i in data.lines.indices where data.lines[i].sha.count > minSHALen {
                data.lines[i].sha = String(data.lines[i].sha.prefix(minSHALen))
            }
        }
        return data
    }

    /// Reads `<sha> <file> (<author> <timestamp> <zone> <line>) <content>`.
    private static func parseLine(_ line: ArraySlice<UInt8>, id: Int, file: [UInt8]) -> BlameLine? {
        let space = UInt8(ascii: " "), open = UInt8(ascii: "("), close = UInt8(ascii: ")")
        let body = line.first == UInt8(ascii: "^") ? line.dropFirst() : line
        guard let shaEnd = body.firstIndex(of: space) else { return nil }

        // The first `)` that follows three numbers closes the header; names and content may hold others.
        var search = body[shaEnd...]
        while let end = search.firstIndex(of: close) {
            search = body[(end + 1)...]
            var rest = body[shaEnd..<end]
            func popNumber() -> Int? {
                let digits = rest.reversed().prefix { $0 != space }.reversed()
                rest = rest.dropLast(digits.count)
                guard rest.last == space else { return nil }
                return Int(String(decoding: digits, as: UTF8.self))
            }
            func dropSpaces() { while rest.last == space { rest.removeLast() } }
            guard popNumber() != nil else { continue }
            dropSpaces()
            guard popNumber() != nil else { continue }
            dropSpaces()
            guard let timestamp = popNumber() else { continue }
            rest.removeLast()

            let name = rest.drop { $0 == space }
            let opening = name.starts(with: file) && !file.isEmpty
                ? name.dropFirst(file.count).firstIndex(of: open)
                : name.indices.last { name[$0] == open && $0 > name.startIndex && name[$0 - 1] == space }
            guard let opening else { continue }
            let text = { (bytes: ArraySlice<UInt8>) in String(decoding: bytes, as: UTF8.self) }
            return BlameLine(
                id: id,
                isFirstInGroup: true,
                sha: text(body[..<shaEnd]),
                file: text(name[..<opening]).trimmingCharacters(in: .whitespaces),
                author: text(name[(opening + 1)...]),
                timestamp: TimeInterval(timestamp),
                content: text(body[(end + 1)...].dropFirst())
            )
        }
        return nil
    }

    private static let cache = AsyncLRUCache<String, BlameData>(capacity: 32)

    public static func clearCache() async {
        await cache.removeAll()
    }

    public static func load(file: String, revision: String = "HEAD", ignoreWhitespace: Bool = false,
                            in repo: URL) async throws -> BlameData {
        // Branch and tag names move, only a full SHA always gives the same blame.
        let isCacheable = TextDiffCommand.isImmutableHexSHA(revision)
        let key = "\(repo.path)|\(revision)|\(file)|\(ignoreWhitespace)"
        if isCacheable, let cached = await cache.get(key) {
            return cached
        }
        let raw = try await Git.run(args(file: file, revision: revision, ignoreWhitespace: ignoreWhitespace), in: repo)
        try Task.checkCancellation()
        let parsed = await Task.detached(priority: .userInitiated) {
            parse(raw, file: file)
        }.value
        try Task.checkCancellation()
        if isCacheable {
            await cache.set(key, value: parsed)
        }
        return parsed
    }
}
