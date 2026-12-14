import Foundation
import Testing
@testable import GitCore

@Test func repositorySettingsWriteToLocalConfig() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-repocfg-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: repo) }
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try await InitCommand.initialize(at: repo)

    let old = await RepositoryConfig.load(in: repo)
    var config = old
    config.userName = "Repo Person"
    config.userEmail = "repo@example.com"
    config.gpgSignCommits = true
    config.signingKey = "ABC123"
    config.pruneOnFetch = true
    try await config.save(in: repo, old: old)

    let text = try String(contentsOf: repo.appendingPathComponent(".git/config"), encoding: .utf8)
    #expect(text.contains("name = Repo Person") && text.contains("gpgsign = true") && text.contains("signingkey = ABC123"))
    #expect(await RepositoryConfig.load(in: repo) == config)

    // Clearing a value unsets it so the global config applies again.
    var cleared = config
    cleared.userEmail = ""
    cleared.gpgSignCommits = false
    #expect(cleared.changes(from: config).map(\.key) == ["user.email", "commit.gpgsign"])
    try await cleared.save(in: repo, old: config)
    #expect(await RepositoryConfig.load(in: repo) == cleared)

    try await IssueTracker.add(IssueTrackerRule(name: "GitHub", regexString: "#(\\d+)", urlTemplate: "https://github.com/o/r/issues/$1"), in: repo)
    #expect(await IssueTracker.loadRules(in: repo).map(\.name) == ["GitHub"])
    try await IssueTracker.remove(name: "GitHub", in: repo)
    #expect(await IssueTracker.loadRules(in: repo).isEmpty)
}

@Test func commitTemplateFillsVariables() {
    let t = CommitTemplate(name: "fix", content: "fix(${branch_name}): ${files_num} files: ${pure_files}")
    #expect(t.apply(branch: "main", files: ["a/b.swift", "c.md"]) == "fix(main): 2 files: b.swift, c.md")
}

@Test func oldUIStateWithoutTemplatesLoads() throws {
    let data = Data(#"{"expandedNodes":["a"],"historyFilters":[]}"#.utf8)
    #expect(try JSONDecoder().decode(RepoUIState.self, from: data).commitTemplates.isEmpty)
}
