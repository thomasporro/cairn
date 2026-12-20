import Foundation

/// One commit as Statistics sees it. `files` is empty until the file pass (`StatisticsLog` with files) ran.
public struct StatCommit: Hashable, Sendable {
    public let date: Date
    public let name: String
    public let email: String
    public let files: [StatFileChange]

    /// Authors are told apart by email, as in C#; a commit without one by its name.
    public var authorKey: String { (email.isEmpty ? name : email).lowercased() }

    public init(date: Date, name: String, email: String, files: [StatFileChange] = []) {
        self.date = date
        self.name = name
        self.email = email
        self.files = files
    }
}

/// One file in a commit's `--numstat`. Binary files have no line counts.
public struct StatFileChange: Hashable, Sendable {
    public let path: String
    public let added: Int?
    public let removed: Int?

    public init(path: String, added: Int?, removed: Int?) {
        self.path = path
        self.added = added
        self.removed = removed
    }
}

extension StatisticsPeriod {
    /// First moment the period counts, the same ranges as the commit chart; nil for All.
    public func start(now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .week: return calendar.date(byAdding: .day, value: -6, to: today)
        case .month: return calendar.date(byAdding: .day, value: -29, to: today)
        case .year:
            let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
            return calendar.date(byAdding: .month, value: -11, to: thisMonth)
        case .all: return nil
        }
    }
}

/// Reads commits for Statistics: authors and dates first (fast), then the same commits with their files.
public enum StatisticsLog {
    static let recordSeparator: Character = "\u{1e}"
    static let fieldSeparator: Character = "\u{1f}"

    public static func args(max: Int = 5000, branchRef: String? = nil, withFiles: Bool) -> [String] {
        var result = ["log", "--date-order", "-\(max)", "--format=%x1e%ct%x1f%aN%x1f%aE"]
        if withFiles { result += ["--numstat", "--no-renames"] }
        if let branchRef, !branchRef.isEmpty {
            result.append(branchRef)
        } else {
            result += ["--branches", "--remotes"]
        }
        return result
    }

    public static func load(in repo: URL, max: Int = 5000, branchRef: String? = nil, withFiles: Bool) async throws -> [StatCommit] {
        parse(try await Git.run(args(max: max, branchRef: branchRef, withFiles: withFiles), in: repo))
    }

    public static func parse(_ output: String) -> [StatCommit] {
        output.split(separator: recordSeparator).compactMap { record in
            var lines = record.split(whereSeparator: \.isNewline)
            guard !lines.isEmpty else { return nil }
            let header = lines.removeFirst().split(separator: fieldSeparator, omittingEmptySubsequences: false)
            guard header.count >= 3, let ts = TimeInterval(header[0]) else { return nil }
            let files = lines.compactMap { line -> StatFileChange? in
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3 else { return nil }
                return StatFileChange(path: unquote(String(parts[2])), added: Int(parts[0]), removed: Int(parts[1]))
            }
            return StatCommit(date: Date(timeIntervalSince1970: ts), name: String(header[1]), email: String(header[2]), files: files)
        }
    }

    // shortcut: drops git's quotes but keeps escapes (\t, \n, \"), only in paths with those characters; decode them if one shows up.
    static func unquote(_ path: String) -> String {
        guard path.count >= 2, path.hasPrefix("\""), path.hasSuffix("\"") else { return path }
        return String(path.dropFirst().dropLast())
    }
}

/// What the Statistics page shows for one period, branch and author. Pure, so it is tested without git.
public struct StatisticsDetail: Sendable {
    public struct PathStat: Identifiable, Hashable, Sendable {
        public let path: String
        public let commits: Int
        public let added: Int
        public let removed: Int
        public var id: String { path }
        public var lines: Int { added + removed }
    }

    public struct AuthorDetail: Hashable, Sendable {
        public let firstCommit: Date
        public let lastCommit: Date
        public let commits: Int
        public let activeDays: Int
        /// Share of the period's commits, 0…1.
        public let share: Double
        public let added: Int
        public let removed: Int
    }

    public let commits: Int
    public let authors: Int
    public let activeDays: Int
    public let added: Int
    public let removed: Int
    /// Commits per weekday (0 = Sunday, as `Calendar` counts minus one) and hour, `[weekday][hour]`.
    public let commitTimes: [[Int]]
    public let files: [PathStat]
    public let folders: [PathStat]
    public let fileTypes: [PathStat]

    /// The label for files that have no extension, and for files at the top of the repository.
    public static let noExtension = "No Extension"
    public static let topLevel = "Top Level"

    public init(commits all: [StatCommit], period: StatisticsPeriod, authorKey: String?, now: Date = Date(), calendar: Calendar = .current, limit: Int = 10) {
        let start = period.start(now: now, calendar: calendar)
        let inPeriod = all.filter { commit in start.map { commit.date >= $0 } ?? true }
        let chosen = authorKey.map { key in inPeriod.filter { $0.authorKey == key } } ?? inPeriod

        commits = chosen.count
        authors = Set(chosen.map(\.authorKey)).count
        activeDays = Set(chosen.map { calendar.startOfDay(for: $0.date) }).count

        var times = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        var added = 0, removed = 0
        var byFile: [String: (Int, Int, Int)] = [:]
        var byFolder: [String: (Int, Int, Int)] = [:]
        var byType: [String: (Int, Int, Int)] = [:]
        for commit in chosen {
            let parts = calendar.dateComponents([.weekday, .hour], from: commit.date)
            if let weekday = parts.weekday, let hour = parts.hour, (1...7).contains(weekday), (0..<24).contains(hour) {
                times[weekday - 1][hour] += 1
            }
            var folders: [String: (Int, Int)] = [:]
            var types: [String: (Int, Int)] = [:]
            for file in commit.files {
                let a = file.added ?? 0, r = file.removed ?? 0
                added += a
                removed += r
                byFile[file.path, default: (0, 0, 0)].0 += 1
                byFile[file.path]!.1 += a
                byFile[file.path]!.2 += r
                let folder = Self.folder(of: file.path)
                folders[folder, default: (0, 0)].0 += a
                folders[folder]!.1 += r
                let type = Self.fileType(of: file.path)
                types[type, default: (0, 0)].0 += a
                types[type]!.1 += r
            }
            // A folder or type counts once per commit, however many of its files changed.
            for (folder, lines) in folders { byFolder[folder, default: (0, 0, 0)] = Self.adding(byFolder[folder], lines) }
            for (type, lines) in types { byType[type, default: (0, 0, 0)] = Self.adding(byType[type], lines) }
        }
        commitTimes = times
        self.added = added
        self.removed = removed
        files = Self.ranked(byFile, limit: limit)
        folders = Self.ranked(byFolder, limit: limit)
        fileTypes = Self.ranked(byType, limit: limit)
    }

    /// Commits per day over the 53 weeks that end with this week, for the heatmap. Ignores the period, follows the author.
    public static func dailyCounts(_ all: [StatCommit], authorKey: String?, now: Date = Date(), calendar: Calendar = .current) -> [Date: Int] {
        let first = heatmapStart(now: now, calendar: calendar)
        var result: [Date: Int] = [:]
        for commit in all where authorKey == nil || commit.authorKey == authorKey {
            let day = calendar.startOfDay(for: commit.date)
            if day >= first { result[day, default: 0] += 1 }
        }
        return result
    }

    /// First day of the heatmap: the start of the week 52 weeks before this one.
    public static func heatmapStart(now: Date, calendar: Calendar) -> Date {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        return calendar.date(byAdding: .weekOfYear, value: -52, to: thisWeek) ?? thisWeek
    }

    /// First and last commit ever (any period) and the author's numbers in the period.
    public static func author(_ key: String, in all: [StatCommit], period: StatisticsPeriod, now: Date = Date(), calendar: Calendar = .current) -> AuthorDetail? {
        let mine = all.filter { $0.authorKey == key }
        guard let first = mine.map(\.date).min(), let last = mine.map(\.date).max() else { return nil }
        let start = period.start(now: now, calendar: calendar)
        let periodTotal = start.map { start in all.count { $0.date >= start } } ?? all.count
        let detail = StatisticsDetail(commits: mine, period: period, authorKey: nil, now: now, calendar: calendar, limit: 0)
        return AuthorDetail(
            firstCommit: first,
            lastCommit: last,
            commits: detail.commits,
            activeDays: detail.activeDays,
            share: periodTotal == 0 ? 0 : Double(detail.commits) / Double(periodTotal),
            added: detail.added,
            removed: detail.removed
        )
    }

    static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return topLevel }
        return String(path[..<slash])
    }

    static func fileType(of path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex else { return noExtension }
        return "." + name[name.index(after: dot)...].lowercased()
    }

    private static func adding(_ current: (Int, Int, Int)?, _ lines: (Int, Int)) -> (Int, Int, Int) {
        let c = current ?? (0, 0, 0)
        return (c.0 + 1, c.1 + lines.0, c.2 + lines.1)
    }

    private static func ranked(_ counts: [String: (Int, Int, Int)], limit: Int) -> [PathStat] {
        guard limit > 0 else { return [] }
        return counts.map { PathStat(path: $0.key, commits: $0.value.0, added: $0.value.1, removed: $0.value.2) }
            .sorted { lhs, rhs in
                if lhs.commits != rhs.commits { return lhs.commits > rhs.commits }
                if lhs.lines != rhs.lines { return lhs.lines > rhs.lines }
                return lhs.path < rhs.path
            }
            .prefix(limit)
            .map { $0 }
    }
}
