import Testing
@testable import GitCore

@Test func conventionalCommitDefaultTypesMatchCSharp() {
    let types = ConventionalCommitType.defaultTypes.map(\.type)
    #expect(types == ["feat", "fix", "wip", "revert", "refactor", "perf", "build", "ci", "docs", "style", "test", "chore"])
}

@Test func conventionalCommitFormatMatchesCSharp() {
    let simple = ConventionalCommitMessage(type: "fix", description: "prevent crash on empty diff")
    #expect(simple.format() == "fix: prevent crash on empty diff")

    let scoped = ConventionalCommitMessage(type: "feat", scope: "ui", description: "add bisect banner")
    #expect(scoped.format() == "feat(ui): add bisect banner")

    let full = ConventionalCommitMessage(
        type: "feat",
        scope: "api",
        description: "switch snapshot loader to Sendable struct",
        detail: "Consolidates parallel git queries into RepositorySnapshot.",
        breakingChanges: "RepoModel.reload now requires GitCore >= 2.0",
        closedIssue: "#128"
    )
    #expect(full.format() == """
    feat(api)!: switch snapshot loader to Sendable struct

    Consolidates parallel git queries into RepositorySnapshot.

    BREAKING CHANGE: RepoModel.reload now requires GitCore >= 2.0

    Closed #128
    """)
}
