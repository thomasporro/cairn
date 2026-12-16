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
