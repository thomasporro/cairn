import Foundation
import Testing
@testable import GitCore

@Test func querySingleCommitAndFullMessageArgsMatchCSharp() {
    #expect(CommitDetailCommand.singleCommitArgs(for: "abc123") == [
        "show",
        "--no-show-signature",
        "--decorate=full",
        "--format=%H%n%P%n%D%n%aN±%aE%n%at%n%cN±%cE%n%ct%n%s",
        "-s",
        "abc123^{commit}",
    ])
    #expect(CommitDetailCommand.fullMessageArgs(for: "abc123") == [
        "show",
        "--no-show-signature",
        "--format=%B",
        "-s",
        "abc123",
    ])
}

@Test func parsesSingleCommitMetadataAndCommitterVisibility() {
    let raw = [
        "1234567890abcdef",
        "aaa111 bbb222",
        "HEAD -> refs/heads/main, tag: refs/tags/v1.0",
        "Alex Rivera±alex@example.com",
        "1700000000",
        "Merge Bot±bot@example.com",
        "1700000100",
        "Fix parser #42",
    ].joined(separator: "\n")

    let details = CommitDetailCommand.parseSingleCommit(raw, fullMessage: "Fix parser #42\n\nResolves JIRA-123.\n")
    #expect(details != nil)
    #expect(details?.sha == "1234567890abcdef")
    #expect(details?.parents == ["aaa111", "bbb222"])
    #expect(details?.refs == ["main", "v1.0"])
    #expect(details?.authorName == "Alex Rivera")
    #expect(details?.authorEmail == "alex@example.com")
    #expect(details?.committerName == "Merge Bot")
    #expect(details?.isCommitterVisible == true)
    #expect(details?.fullMessage == "Fix parser #42\n\nResolves JIRA-123.")
}

@Test func issueTrackerParsesConfigAndBuildsClickableLinks() {
    let config = """
    user.name=Alex
    issuetracker.github.regex=#(\\d+)
    issuetracker.github.url=https://github.com/org/repo/issues/$1
    issuetracker.jira.regex=([A-Z]+-\\d+)
    issuetracker.jira.url=https://jira.example.com/browse/$1
    """

    let rules = IssueTracker.parseConfig(config, isShared: true)
    #expect(rules.count == 2)
    #expect(rules[0].name == "github")
    #expect(rules[0].isShared == true)

    let message = "Fix diff view (#42) and see PROJ-108 for context"
    let matches = IssueTracker.findLinks(in: message, rules: rules)
    #expect(matches.count == 2)
    #expect(matches[0].text == "#42")
    #expect(matches[0].url.absoluteString == "https://github.com/org/repo/issues/42")
    #expect(matches[1].text == "PROJ-108")
    #expect(matches[1].url.absoluteString == "https://jira.example.com/browse/PROJ-108")
}
