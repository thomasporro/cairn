import Foundation
import Testing
@testable import GitCore

@Test func statisticsArgsMatchCSharp() {
    #expect(StatisticsCommand.args() == ["log", "--date-order", "-5000", "--format=%ct$%aN±%aE", "--branches", "--remotes"])
    #expect(StatisticsCommand.args(max: 200, branchRef: "refs/heads/main")
        == ["log", "--date-order", "-200", "--format=%ct$%aN±%aE", "refs/heads/main"])
}

@Test func statisticsParserAggregatesByPeriodAndAuthor() {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let oneDayAgo = Int(now.addingTimeInterval(-86_400).timeIntervalSince1970)
    let tenDaysAgo = Int(now.addingTimeInterval(-10 * 86_400).timeIntervalSince1970)
    let sixtyDaysAgo = Int(now.addingTimeInterval(-60 * 86_400).timeIntervalSince1970)

    let output = """
    \(oneDayAgo)$Alex Rivera±alex@example.com
    \(oneDayAgo)$Alex Rivera±alex@example.com
    \(tenDaysAgo)$Sam Chen±sam@example.com
    \(sixtyDaysAgo)$Alex Rivera±alex@example.com
    """

    let stats = StatisticsCommand.parse(output, now: now, calendar: Calendar(identifier: .gregorian))
    #expect(stats.week.total == 2)
    #expect(stats.week.authors.count == 1)
    #expect(stats.week.authors[0].name == "Alex Rivera")
    #expect(stats.week.authors[0].count == 2)

    #expect(stats.month.total == 3)
    #expect(stats.month.authors.map(\.name) == ["Alex Rivera", "Sam Chen"])
    #expect(stats.month.authors.map(\.count) == [2, 1])

    #expect(stats.year.total == 4)
    #expect(stats.all.total == 4)
    #expect(stats.all.authors.first?.count == 3)
}

@Test func allTimeStatisticsKeepRecentYears() throws {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let old = Int(now.timeIntervalSince1970) - 20 * 366 * 86_400
    let stats = StatisticsCommand.parse("\(old)$A±a@x\n1700000000$A±a@x\n", now: now, calendar: Calendar(identifier: .gregorian))
    #expect(stats.all.total == 2)
    #expect(stats.all.buckets.count == 120)
    #expect(stats.all.buckets.last?.total == 1)
}

@Test func statisticsLogArgsAddFilesOnlyWhenAsked() {
    #expect(StatisticsLog.args(withFiles: false) == ["log", "--date-order", "-5000", "--format=%x1e%ct%x1f%aN%x1f%aE", "--branches", "--remotes"])
    #expect(StatisticsLog.args(branchRef: "refs/heads/main", withFiles: true)
        == ["log", "--date-order", "-5000", "--format=%x1e%ct%x1f%aN%x1f%aE", "--numstat", "--no-renames", "refs/heads/main"])
}

@Test func statisticsLogParsesNumstatWithBinaryAndQuotedPaths() {
    let output = "\u{1e}1700000000\u{1f}Anna Bell\u{1f}Anna@X.dev\n\n3\t1\tSources/App/main.swift\n-\t-\tdocs/logo.png\n1\t0\t\"weird\\\"name.txt\"\n"
        + "\u{1e}1700003600\u{1f}Bo\u{1f}\n"
    let commits = StatisticsLog.parse(output)
    #expect(commits.count == 2)
    #expect(commits[0].authorKey == "anna@x.dev")
    #expect(commits[0].files == [
        StatFileChange(path: "Sources/App/main.swift", added: 3, removed: 1),
        StatFileChange(path: "docs/logo.png", added: nil, removed: nil),
        StatFileChange(path: "weird\\\"name.txt", added: 1, removed: 0),
    ])
    #expect(commits[1].authorKey == "bo")
    #expect(commits[1].files.isEmpty)
}

@Test func statisticsDetailCountsPeriodAuthorTimesAndHotspots() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12)))
    func at(_ day: Int, _ hour: Int, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    let commits = [
        StatCommit(date: at(18, 9), name: "A", email: "a@x", files: [
            StatFileChange(path: "Sources/a.swift", added: 10, removed: 2),
            StatFileChange(path: "Sources/b.swift", added: 1, removed: 1),
        ]),
        StatCommit(date: at(18, 15), name: "A", email: "a@x", files: [StatFileChange(path: "Sources/a.swift", added: 4, removed: 0)]),
        StatCommit(date: at(19, 9), name: "B", email: "b@x", files: [StatFileChange(path: "Makefile", added: 1, removed: 0)]),
        StatCommit(date: at(1, 9, month: 1), name: "B", email: "b@x", files: [StatFileChange(path: "Makefile", added: 50, removed: 0)]),
    ]

    let week = StatisticsDetail(commits: commits, period: .week, authorKey: nil, now: now, calendar: calendar)
    #expect(week.commits == 3)
    #expect(week.authors == 2)
    #expect(week.activeDays == 2)
    #expect(week.added == 16 && week.removed == 3)
    #expect(week.commitTimes[calendar.component(.weekday, from: at(18, 9)) - 1][9] == 1)
    #expect(week.files.map(\.path) == ["Sources/a.swift", "Sources/b.swift", "Makefile"])
    #expect(week.files[0].commits == 2 && week.files[0].added == 14)
    // Sources counts once for the commit that touched two of its files.
    #expect(week.folders.first == StatisticsDetail.PathStat(path: "Sources", commits: 2, added: 15, removed: 3))
    #expect(week.folders.contains { $0.path == StatisticsDetail.topLevel })
    #expect(week.fileTypes.map(\.path) == [".swift", StatisticsDetail.noExtension])

    let onlyB = StatisticsDetail(commits: commits, period: .all, authorKey: "b@x", now: now, calendar: calendar)
    #expect(onlyB.commits == 2 && onlyB.added == 51)

    let author = try #require(StatisticsDetail.author("b@x", in: commits, period: .week, now: now, calendar: calendar))
    #expect(author.firstCommit == at(1, 9, month: 1))
    #expect(author.lastCommit == at(19, 9))
    #expect(author.commits == 1)
    #expect(abs(author.share - 1.0 / 3.0) < 0.0001)

    let days = StatisticsDetail.dailyCounts(commits, authorKey: "a@x", now: now, calendar: calendar)
    #expect(days[calendar.startOfDay(for: at(18, 9))] == 2)
    #expect(days.count == 1)
}

@Test func statisticsFileTypeAndFolderNames() {
    #expect(StatisticsDetail.fileType(of: "a/B.Swift") == ".swift")
    #expect(StatisticsDetail.fileType(of: ".gitignore") == StatisticsDetail.noExtension)
    #expect(StatisticsDetail.fileType(of: "Makefile") == StatisticsDetail.noExtension)
    #expect(StatisticsDetail.folder(of: "a/b/c.txt") == "a/b")
    #expect(StatisticsDetail.folder(of: "c.txt") == StatisticsDetail.topLevel)
}
