import Foundation
@testable import GitCore
import Testing

@Suite("Commit identity")
struct CommitIdentityTests {
    private let folder: URL
    private let repo: URL
    private let env: [String: String]
    private let work = HostingAccount(provider: .github, organization: "Contoso", commitName: "Work", commitEmail: "me@contoso.example")
    private let home = HostingAccount(provider: .gitlab, commitName: "Home", commitEmail: "me@home.example")

    init() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-identity-\(UUID().uuidString)")
        repo = folder.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        env = ["GIT_CONFIG_GLOBAL": folder.appendingPathComponent("global").path]
        try write("[user]\n\tname = Global\n\temail = me@global.example\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n", to: "global")
        _ = try await git("init", "--initial-branch=main")
    }

    private func write(_ text: String, to name: String) throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.run(args, in: repo, extraEnv: env).trimmingCharacters(in: .newlines)
    }

    private func load(_ accounts: HostingAccount...) async -> CommitIdentity {
        await CommitIdentity.$testAccounts.withValue(accounts) { await CommitIdentity.load(in: repo, extraEnv: env) }
    }

    private func emails(_ accounts: HostingAccount...) async -> String {
        await CommitIdentity.$testAccounts.withValue(accounts) { await CommitIdentity.load(in: repo, extraEnv: env).email.value }
    }

    @Test func repositoryThenAccountThenGlobalForEachValue() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await load(work).email == .init(value: "me@global.example", source: .git))
        try await git("remote", "add", "origin", "git@github.com:contoso/app.git")
        #expect(await load(work).name == .init(value: "Work", source: .account(work)))
        #expect(await load(HostingAccount(provider: .github)).name.source == .git)
        #expect(await load().name.source == .git)

        try await git("config", "user.email", "me@repo.example")
        let mixed = await load(work)
        #expect(mixed.email == .init(value: "me@repo.example", source: .repository))
        #expect(mixed.name.source == .account(work))

        // Only an email in the account.
        try await git("config", "--unset", "user.email")
        let half = HostingAccount(provider: .github, commitEmail: "half@contoso.example")
        let found = await load(half)
        #expect(found.name.value == "Global" && found.email.value == "half@contoso.example")

        try await AccountChoice.save(.savedCredentials, host: "github.com", in: repo)
        #expect(await load(work).name.source == .git)
    }

    @Test func includeIfBeatsTheAccountButAPlainIncludeDoesNot() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try await git("remote", "add", "origin", "https://github.com/contoso/app.git")
        // The same values in both files: only the file tells them apart.
        try write("[user]\n\tname = Global\n\temail = me@global.example\n", to: "extra")
        try write("[user]\n\tname = Global\n\temail = me@global.example\n[include]\n\tpath = extra\n", to: "global")
        #expect(await load(work).name.source == .account(work))
        try write("[user]\n\tname = Global\n\temail = me@global.example\n[includeIf \"gitdir:\(folder.lastPathComponent)/repo/\"]\n\tpath = extra\n", to: "global")
        let own = await load(work)
        #expect(own.name.source == .repository && own.email.source == .repository)
        try write("[user]\n\tname = Global\n[includeIf \"gitdir:/elsewhere/\"]\n\tpath = extra\n", to: "global")
        #expect(await load(work).email.source == .account(work))
    }

    @Test func theRemoteIsTheUpstreamThenOriginThenTheOnlyOne() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try await git("remote", "add", "work", "https://github.com/contoso/app.git")
        #expect(await emails(work, home) == "me@contoso.example")
        try await git("remote", "add", "other", "https://gitlab.com/me/app.git")
        #expect(await emails(work, home) == "me@global.example")
        try await git("remote", "rename", "other", "origin")
        #expect(await emails(work, home) == "me@home.example")
        try await git("config", "branch.main.remote", "work")
        #expect(await emails(work, home) == "me@contoso.example")
    }

    @Test func severalAccountsAreUsedOnlyWhenTheyAgree() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try await git("remote", "add", "origin", "https://github.com/contoso/app.git")
        var twin = HostingAccount(provider: .github, organization: "contoso", commitName: "Work", commitEmail: "me@contoso.example")
        #expect(await load(work, twin).name.value == "Work")
        twin.commitEmail = "admin@contoso.example"
        let unclear = await load(work, twin)
        #expect(unclear.isAmbiguous && unclear.name.source == .git)
        try await AccountChoice.save(.account(twin.id), host: "github.com", in: repo)
        #expect(await load(work, twin).email.value == "admin@contoso.example")
    }

    /// Real git: who made what, and that the config stays as it was.
    @Test func everyCommandThatCommitsUsesTheAccount() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try await git("remote", "add", "origin", "https://github.com/contoso/app.git")
        // By someone else, before there was an account.
        try await git("commit", "--allow-empty", "-m", "base")
        try await git("branch", "side")
        func commit(_ name: String) async throws {
            try write(name, to: "repo/\(name)")
            try await git("add", name)
            try await git("commit", "-m", name)
        }
        let config = try String(contentsOf: repo.appendingPathComponent(".git/config"), encoding: .utf8)
        let old = "me@global.example me@global.example", new = "me@contoso.example me@contoso.example", mixed = "me@global.example me@contoso.example"
        func people(_ ref: String = "HEAD") async throws -> String { try await git("log", "-1", "--format=%ae %ce", ref) }

        try await commit("old")
        #expect(try await people() == old)
        try await CommitIdentity.$testAccounts.withValue([work]) {
            try await git("commit", "--amend", "-m", "amended")
            #expect(try await people() == mixed)
            try await git("commit", "--amend", "--reset-author", "-m", "amended")
            #expect(try await people() == new)
            try await commit("new")
            #expect(try await people() == new)
            try await git("tag", "-a", "v1", "-m", "v1")
            #expect(try await git("for-each-ref", "--format=%(taggeremail)", "refs/tags/v1") == "<me@contoso.example>")
            try await git("revert", "--no-edit", "HEAD")
            #expect(try await people() == new)
            try write("changed", to: "repo/old")
            try await git("stash", "push")
            #expect(try await people("stash@{0}") == new)
            try await git("stash", "drop")
            try await git("switch", "side")
        }
        try await commit("theirs")
        try await CommitIdentity.$testAccounts.withValue([work]) {
            try await git("cherry-pick", "main~1")
            #expect(try await people() == new)
            try await git("merge", "--no-edit", "main")
            #expect(try await people() == new)
            try await git("reset", "--hard", "HEAD~2")
            #expect(try await people() == old)
            try await git("-c", "core.commentChar=^", "rebase", "main")
            #expect(try await people() == mixed)
            try await git("reset", "--hard", "main~1")
            try await commit("mine")
            // The other entry point, as Pull uses it.
            try await Git.runStreaming(["pull", "--no-rebase", "--no-edit", ".", "main"], in: repo, extraEnv: env) { _ in }
            #expect(try await people() == new)
        }
        #expect(try String(contentsOf: repo.appendingPathComponent(".git/config"), encoding: .utf8) == config)
    }

    @Test func onlyCommandsThatCommitLookForAnAccount() {
        for args in [["stash", "list"], ["tag", "-l"], ["tag", "--no-sign", "v1", "HEAD"], ["fetch"], ["-c", "a=commit", "log"], []] {
            #expect(!CommitIdentity.isNeeded(for: args), "\(args)")
        }
        #expect(CommitIdentity.isNeeded(for: ["--literal-pathspecs", "stash", "push"]))
        #expect(CommitIdentity.isNeeded(for: RebaseCommand.args(onto: "main")))
    }

    @Test func anAccountKeepsItsIdentityInTheFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"))
        let plain = HostingAccount(provider: .gitea, commitName: "  ", commitEmail: "")
        try store.saveAccounts([work, plain])
        #expect(try store.loadAccounts() == [work, plain])
        #expect(!plain.hasIdentity)
    }
}
