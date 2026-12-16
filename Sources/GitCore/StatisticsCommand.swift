import Foundation

public enum StatisticsPeriod: String, CaseIterable, Identifiable, Sendable {
    case week
    case month
    case year
    case all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }
}

public struct AuthorStat: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let email: String
    public let count: Int

    public init(id: String, name: String, email: String, count: Int) {
        self.id = id
        self.name = name
        self.email = email
        self.count = count
    }
}

public struct StatBucket: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let total: Int
    public let authorCount: Int

    public init(id: String, label: String, total: Int, authorCount: Int = 0) {
        self.id = id
        self.label = label
        self.total = total
        self.authorCount = authorCount
    }
}

public struct StatisticsReport: Sendable {
    public let period: StatisticsPeriod
    public let total: Int
    public let authors: [AuthorStat]
    public let buckets: [StatBucket]
    private let perAuthorBuckets: [String: [String: Int]]

    public init(
        period: StatisticsPeriod,
        total: Int,
        authors: [AuthorStat],
        buckets: [StatBucket],
        perAuthorBuckets: [String: [String: Int]] = [:]
    ) {
        self.period = period
        self.total = total
        self.authors = authors
        self.buckets = buckets
        self.perAuthorBuckets = perAuthorBuckets
    }

    public func buckets(for authorID: String?) -> [StatBucket] {
        guard let authorID, let counts = perAuthorBuckets[authorID] else { return buckets }
        return buckets.map { bucket in
            StatBucket(id: bucket.id, label: bucket.label, total: bucket.total, authorCount: counts[bucket.id] ?? 0)
        }
    }
}

public struct RepositoryStatistics: Sendable {
    public let week: StatisticsReport
    public let month: StatisticsReport
    public let year: StatisticsReport
    public let all: StatisticsReport

    public func report(for period: StatisticsPeriod) -> StatisticsReport {
        switch period {
        case .week: week
        case .month: month
        case .year: year
        case .all: all
        }
    }
}

/// Commit statistics query & aggregation, mirroring C# `Commands/Statistics.cs` and `Models/Statistics.cs`.
public enum StatisticsCommand {
    public static func args(max: Int = 5000, branchRef: String? = nil) -> [String] {
        var result = ["log", "--date-order", "-\(max)", "--format=%ct$%aN±%aE"]
        if let branchRef, !branchRef.isEmpty {
            result.append(branchRef)
        } else {
            result.append(contentsOf: ["--branches", "--remotes"])
        }
        return result
    }

    public static func load(in repo: URL, max: Int = 5000, branchRef: String? = nil) async throws -> RepositoryStatistics {
        let output = try await Git.run(args(max: max, branchRef: branchRef), in: repo)
        return parse(output)
    }

    public static func parse(_ output: String, now: Date = Date(), calendar: Calendar = .current) -> RepositoryStatistics {
        struct Entry {
            let date: Date
            let emailKey: String
            let name: String
            let email: String
        }

        var entries: [Entry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let dollar = line.firstIndex(of: "$"),
                  let ts = TimeInterval(line[..<dollar])
            else { continue }
            let authorPart = String(line[line.index(after: dollar)...])
            let (name, email): (String, String)
            if let sep = authorPart.firstIndex(of: "±") {
                name = String(authorPart[..<sep])
                email = String(authorPart[authorPart.index(after: sep)...])
            } else {
                name = authorPart
                email = ""
            }
            let emailKey = (email.isEmpty ? name : email).lowercased()
            entries.append(Entry(date: Date(timeIntervalSince1970: ts), emailKey: emailKey, name: name, email: email))
        }

        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let monthStart = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        let yearComps = calendar.dateComponents([.year, .month], from: today)
        let thisMonthStart = calendar.date(from: yearComps) ?? today
        let yearStart = calendar.date(byAdding: .month, value: -11, to: thisMonthStart) ?? thisMonthStart

        let weekdaySymbols = calendar.shortWeekdaySymbols
        let dayFmt = DateFormatter()
        dayFmt.calendar = calendar
        dayFmt.dateFormat = "MM/dd"

        let monthFmt = DateFormatter()
        monthFmt.calendar = calendar
        monthFmt.dateFormat = "yyyy/MM"

        let shortMonthFmt = DateFormatter()
        shortMonthFmt.calendar = calendar
        shortMonthFmt.dateFormat = "MMM"

        func buildReport(
            period: StatisticsPeriod,
            bucketsSpec: [(id: String, label: String)],
            bucketID: (Date) -> String?
        ) -> StatisticsReport {
            var totals: [String: Int] = [:]
            var authorCounts: [String: Int] = [:]
            var authorNames: [String: (String, String)] = [:]
            var perAuthor: [String: [String: Int]] = [:]
            var totalCommits = 0

            for entry in entries {
                guard let key = bucketID(entry.date) else { continue }
                totalCommits += 1
                totals[key, default: 0] += 1
                authorCounts[entry.emailKey, default: 0] += 1
                if authorNames[entry.emailKey] == nil {
                    authorNames[entry.emailKey] = (entry.name, entry.email)
                }
                perAuthor[entry.emailKey, default: [:]][key, default: 0] += 1
            }

            let authors = authorCounts.map { key, count in
                let info = authorNames[key] ?? (key, "")
                return AuthorStat(id: key, name: info.0, email: info.1, count: count)
            }.sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

            let buckets = bucketsSpec.map { spec in
                StatBucket(id: spec.id, label: spec.label, total: totals[spec.id] ?? 0)
            }

            return StatisticsReport(
                period: period,
                total: totalCommits,
                authors: authors,
                buckets: buckets,
                perAuthorBuckets: perAuthor
            )
        }

        // Week: last 7 days
        let weekSpecs: [(String, String)] = (0..<7).compactMap { offset in
            guard let d = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            let wd = calendar.component(.weekday, from: d) - 1
            let label = (wd >= 0 && wd < weekdaySymbols.count) ? weekdaySymbols[wd] : dayFmt.string(from: d)
            return (dayFmt.string(from: d), label)
        }
        let weekSet = Set(weekSpecs.map(\.0))
        let weekReport = buildReport(period: .week, bucketsSpec: weekSpecs) { date in
            let day = calendar.startOfDay(for: date)
            guard day >= weekStart else { return nil }
            let key = dayFmt.string(from: day)
            return weekSet.contains(key) ? key : nil
        }

        // Month: last 30 days
        let monthSpecs: [(String, String)] = (0..<30).compactMap { offset in
            guard let d = calendar.date(byAdding: .day, value: offset, to: monthStart) else { return nil }
            let key = dayFmt.string(from: d)
            return (key, key)
        }
        let monthSet = Set(monthSpecs.map(\.0))
        let monthReport = buildReport(period: .month, bucketsSpec: monthSpecs) { date in
            let day = calendar.startOfDay(for: date)
            guard day >= monthStart else { return nil }
            let key = dayFmt.string(from: day)
            return monthSet.contains(key) ? key : nil
        }

        // Year: last 12 months
        let yearSpecs: [(String, String)] = (0..<12).compactMap { offset in
            guard let d = calendar.date(byAdding: .month, value: offset, to: yearStart) else { return nil }
            return (monthFmt.string(from: d), shortMonthFmt.string(from: d))
        }
        let yearSet = Set(yearSpecs.map(\.0))
        let yearReport = buildReport(period: .year, bucketsSpec: yearSpecs) { date in
            guard date >= yearStart else { return nil }
            let key = monthFmt.string(from: date)
            return yearSet.contains(key) ? key : nil
        }

        // All time: monthly buckets from earliest to latest commit (or current month if empty)
        let allSpecs: [(String, String)]
        if let minDate = entries.map(\.date).min(), let maxDate = entries.map(\.date).max() {
            let startC = calendar.dateComponents([.year, .month], from: minDate)
            let endC = calendar.dateComponents([.year, .month], from: maxDate)
            let end = calendar.date(from: endC) ?? maxDate
            // At most the latest 10 years; older commits still count in the totals.
            let oldest = calendar.date(byAdding: .month, value: -119, to: end) ?? end
            var cursor = max(calendar.date(from: startC) ?? minDate, oldest)
            var list: [(String, String)] = []
            while cursor <= end {
                let k = monthFmt.string(from: cursor)
                list.append((k, k))
                guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
                cursor = next
            }
            allSpecs = list
        } else {
            let k = monthFmt.string(from: today)
            allSpecs = [(k, k)]
        }
        let allReport = buildReport(period: .all, bucketsSpec: allSpecs) { date in
            monthFmt.string(from: date)
        }

        return RepositoryStatistics(week: weekReport, month: monthReport, year: yearReport, all: allReport)
    }
}
