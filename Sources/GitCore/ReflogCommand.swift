import Foundation

/// A single parsed entry from `git reflog`.
public struct ReflogEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let sha: String
    public let shortSHA: String
    public let selector: String
    public let action: String
    public let message: String
    public let commitSubject: String
    public let authorName: String
    public let authorDate: Date

    public init(
        id: String? = nil,
        sha: String,
        shortSHA: String,
        selector: String,
        action: String,
        message: String,
        commitSubject: String,
        authorName: String,
        authorDate: Date
    ) {
        self.id = id ?? "\(selector):\(sha)"
        self.sha = sha
        self.shortSHA = shortSHA
        self.selector = selector
        self.action = action
        self.message = message
        self.commitSubject = commitSubject
        self.authorName = authorName
        self.authorDate = authorDate
    }
}

/// Runs and parses `git reflog` for recovering lost commits, branches, or resets.
public enum ReflogCommand {
    public static let defaultMaxCount = 200
    private static let separator: Character = "\u{1F}"

    public static func args(ref: String = "HEAD", maxCount: Int = defaultMaxCount) -> [String] {
        [
            "reflog",
            "show",
            "--max-count=\(maxCount)",
            "--format=%H%x1f%h%x1f%gd%x1f%gs%x1f%s%x1f%an%x1f%at",
            ref,
        ]
    }

    public static func parse(_ output: String) -> [ReflogEntry] {
        var entries: [ReflogEntry] = []
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 7 else { continue }

            let sha = fields[0]
            let shortSHA = fields[1].isEmpty ? String(sha.prefix(7)) : fields[1]
            let selector = fields[2]
            let rawSubject = fields[3]
            let commitSubject = fields[4]
            let authorName = fields[5]
            let timestamp = TimeInterval(fields[6].trimmingCharacters(in: .whitespaces)) ?? 0

            let (action, message) = splitReflogSubject(rawSubject)
            entries.append(ReflogEntry(
                id: "\(entries.count):\(selector):\(sha)",
                sha: sha,
                shortSHA: shortSHA,
                selector: selector,
                action: action,
                message: message,
                commitSubject: commitSubject,
                authorName: authorName,
                authorDate: Date(timeIntervalSince1970: timestamp)
            ))
        }
        return entries
    }

    public static func load(
        ref: String = "HEAD",
        maxCount: Int = defaultMaxCount,
        in repo: URL
    ) async throws -> [ReflogEntry] {
        let output = try await Git.run(args(ref: ref, maxCount: maxCount), in: repo)
        return parse(output)
    }

    public static func filter(_ entries: [ReflogEntry], query: String) -> [ReflogEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            entry.selector.lowercased().contains(needle)
                || entry.sha.lowercased().contains(needle)
                || entry.shortSHA.lowercased().contains(needle)
                || entry.action.lowercased().contains(needle)
                || entry.message.lowercased().contains(needle)
                || entry.commitSubject.lowercased().contains(needle)
                || entry.authorName.lowercased().contains(needle)
        }
    }

    private static func splitReflogSubject(_ raw: String) -> (action: String, message: String) {
        guard let colon = raw.firstIndex(of: ":") else {
            return (raw.trimmingCharacters(in: .whitespaces), raw)
        }
        let action = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
        let detail = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return (action, detail.isEmpty ? raw : detail)
    }
}
