import Foundation
import Testing
@testable import GitCore

@Test func repositorySettingsWriteToLocalConfig() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-repocfg-\(UUID().uuidString)")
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
    cleared.gpgSignCommits = nil
    #expect(cleared.changes(from: config).map(\.key) == ["user.email", "commit.gpgsign"])
    try await cleared.save(in: repo, old: config)
    #expect(await RepositoryConfig.load(in: repo) == cleared)

    try await IssueTracker.add(IssueTrackerRule(name: "GitHub", regexString: "#(\\d+)", urlTemplate: "https://github.com/o/r/issues/$1"), in: repo)
    #expect(await IssueTracker.loadRules(in: repo).map(\.name) == ["GitHub"])
    try await IssueTracker.remove(name: "GitHub", in: repo)
    #expect(await IssueTracker.loadRules(in: repo).isEmpty)
}

@Test func signingOffForOneRepositoryBeatsTheGlobalSetting() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-signing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    let global = repo.appendingPathComponent("global.gitconfig"), included = repo.appendingPathComponent("signing.gitconfig")
    try "[include]\n\tpath = signing.gitconfig\n".write(to: global, atomically: true, encoding: .utf8)
    // A key that can't exist, so a commit that tries to sign fails.
    try "[commit]\n\tgpgsign = yes\n[gpg]\n\tformat = ssh\n[user]\n\tsigningkey = /nonexistent/key\n\tname = Test\n\temail = test@example.com\n"
        .write(to: included, atomically: true, encoding: .utf8)
    let env = ["GIT_CONFIG_GLOBAL": global.path]
    _ = try await Git.run(["init"], in: repo)
    let commit = ["commit", "--allow-empty", "-m", "one"]
    await #expect(throws: GitError.self) { try await Git.run(commit, in: repo, extraEnv: env) }

    let old = await RepositoryConfig.load(in: repo)
    #expect(old.gpgSignCommits == nil)
    var off = old
    off.gpgSignCommits = false
    try await off.save(in: repo, old: old)
    #expect(try await Git.run(["config", "--local", "commit.gpgsign"], in: repo) == "false\n")
    #expect(await RepositoryConfig.load(in: repo) == off)
    #expect(await GitConfig.inheritedBool("commit.gpgsign", in: repo, globalFile: global))
    _ = try await Git.run(commit, in: repo, extraEnv: env)

    try await old.save(in: repo, old: off)
    #expect(await RepositoryConfig.load(in: repo).gpgSignCommits == nil)
}

@Test func tagSigningAndPruneCanBeTurnedOffToo() {
    let old = RepositoryConfig.parse("")
    var off = old
    off.gpgSignTags = false
    off.pruneOnFetch = false
    #expect(off.changes(from: old).map { "\($0.key)=\($0.value)" } == ["tag.gpgsign=false", "fetch.prune=false"])
    #expect(old.changes(from: off).map(\.value) == ["", ""])
    #expect(RepositoryConfig.parse("tag.gpgsign=false\nfetch.prune=no\n") == off)
}

@Test func signingReadsEverySpellingGitAccepts() {
    for (line, expected) in [("=true", true), ("=Yes", true), ("=on", true), ("=1", true), ("", true),
                             ("=false", false), ("=no", false), ("=off", false), ("=0", false), ("=", false)] {
        let config = RepositoryConfig.parse("commit.gpgsign\(line)\n")
        #expect(config.gpgSignCommits == expected, "commit.gpgsign\(line)")
        #expect(config.changes(from: config).isEmpty)
    }
    #expect(RepositoryConfig.parse("").gpgSignCommits == nil)
}

@Test func commitTemplateFillsVariables() {
    let t = CommitTemplate(name: "fix", content: "fix(${branch_name}): ${files_num} files: ${pure_files}")
    #expect(t.apply(branch: "main", files: ["a/b.swift", "c.md"]) == "fix(main): 2 files: b.swift, c.md")
}

@Test func oldUIStateWithoutTemplatesLoads() throws {
    let data = Data(#"{"expandedNodes":["a"],"historyFilters":[]}"#.utf8)
    #expect(try JSONDecoder().decode(RepoUIState.self, from: data).commitTemplates.isEmpty)
}

@Test func savedFetchOptionsStayWithTheirRepository() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("ui-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = RepoUIStateStore(fileURL: file)
    let options = FetchOptions(remote: "upstream", prune: true, noTags: true)
    try store.save(RepoUIState(savedFetch: options), for: "/tmp/a")
    try store.save(RepoUIState(savedFetch: FetchOptions()), for: "/tmp/all")
    try store.save(RepoUIState(), for: "/tmp/b")
    #expect(store.load(for: "/tmp/a").savedFetch == options)
    #expect(store.load(for: "/tmp/all").savedFetch == FetchOptions(remote: nil))
    #expect(store.load(for: "/tmp/b").savedFetch == nil)
}
