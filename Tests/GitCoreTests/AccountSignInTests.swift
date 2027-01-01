import Foundation
@testable import GitCore
import os
import Security
import Testing

private final class Tokens: HostingTokenStorage {
    private let items = OSAllocatedUnfairLock(initialState: [String: Data]())
    /// As after an update: reads without a dialog are refused.
    let isLocked = OSAllocatedUnfairLock(initialState: false)
    /// What the user answers in the macOS dialog: Always Allow, or Deny.
    let allows = OSAllocatedUnfairLock(initialState: true)

    func read(_ key: String, interactive: Bool) throws -> Data? {
        guard let data = items.withLock({ $0[key] }) else { return nil }
        if interactive, allows.withLock({ $0 }) { isLocked.withLock { $0 = false } }
        if isLocked.withLock({ $0 }) { throw KeychainError(status: errSecInteractionNotAllowed) }
        return data
    }
    func write(_ data: Data, for key: String) throws { items.withLock { $0[key] = data } }
    func delete(_ key: String) throws { items.withLock { $0[key] = nil } }
}

@Suite("Signing in with accounts")
struct AccountSignInTests {
    private let folder: URL
    private let tokens = Tokens()
    private let store: HostingAccountStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-sign-in-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: tokens)
    }

    private func signIn(_ prompts: AccountSignIn.Prompts? = nil) -> AccountSignIn {
        AccountSignIn(store: store, helperPath: "/Applications/My Cairn's.app/Cairn", prompts: prompts)
    }

    private func save(_ accounts: HostingAccount...) throws {
        try store.saveAccounts(accounts)
        for account in accounts { try store.saveToken("token-of-\(account.username)", for: account) }
    }

    // MARK: Matching

    private let anyone = HostingAccount(provider: .github, username: "any")
    private let contoso = HostingAccount(provider: .github, organization: "Contoso", username: "work")
    private let contosoToo = HostingAccount(provider: .github, organization: "contoso", username: "admin")
    private let fabrikam = HostingAccount(provider: .github, organization: "Fabrikam", username: "other")

    @Test func ownerBeatsAnAccountForAllAndAChoiceBeatsBoth() {
        let address = "https://github.com/contoso/app.git"
        #expect(HostingAccount.match([anyone, contoso, fabrikam], address: address) == .account(contoso))
        #expect(HostingAccount.match([anyone, contoso], address: address, choice: .account(anyone.id)) == .account(anyone))
        #expect(HostingAccount.match([anyone, contoso], address: address, choice: .savedCredentials) == .none)
        #expect(HostingAccount.match([anyone, fabrikam], address: address) == .account(anyone))
        #expect(HostingAccount.match([fabrikam], address: address) == .none)
        #expect(HostingAccount.match([contoso, contosoToo, anyone], address: address) == .several([contoso, contosoToo]))
        // A removed account.
        #expect(HostingAccount.match([contoso], address: address, choice: .account(UUID())) == .account(contoso))
        // The start of a name is not the owner.
        #expect(HostingAccount.match([contoso], address: "https://github.com/contoso-labs/app") == .none)
    }

    @Test func hostPortAndSchemeMustMatch() {
        let server = HostingAccount(provider: .gitea, host: "https://Git.Example.com:8443/")
        #expect(server.host == "git.example.com:8443")
        #expect(HostingAccount.match([server], address: "https://git.example.com:8443/a/b") == .account(server))
        for address in ["https://git.example.com/a/b", "https://git.example.com:9443/a/b", "http://git.example.com:8443/a/b",
                        "git@git.example.com:a/b.git", "https://git.example.com.evil.test:8443/a/b", "/local/path"] {
            #expect(HostingAccount.match([server], address: address) == .none, "\(address)")
        }
        #expect(HostingAccount(provider: .github, host: "github.com:443").covers(host: "GitHub.com"))
        // An account chosen for another host is ignored.
        #expect(HostingAccount.match([anyone, server], address: "https://git.example.com:8443/a/b", choice: .account(anyone.id)) == .account(server))
    }

    @Test func azureCoversBothAddressesAndGitLabGroupsNest() {
        let azure = HostingAccount(provider: .azureDevOps, organization: "Contoso")
        for address in ["https://Contoso@dev.azure.com/Contoso/My%20App/_git/app", "https://contoso.visualstudio.com/App/_git/app"] {
            #expect(HostingAccount.match([azure], address: address) == .account(azure), "\(address)")
        }
        #expect(HostingAccount.match([azure], address: "https://fabrikam.visualstudio.com/App/_git/app") == .none)
        #expect(!HostingAccount(provider: .gitea, host: "dev.azure.com").covers(host: "contoso.visualstudio.com"))
        let group = HostingAccount(provider: .gitlab, organization: "acme/mobile")
        #expect(HostingAccount.match([group], address: "https://gitlab.com/acme/mobile/ios/app.git") == .account(group))
        #expect(HostingAccount.match([group], address: "https://gitlab.com/acme/web.git") == .none)
    }

    // MARK: Choice and addresses of a repository

    @Test func choiceIsSharedByWorktreesAndAddressesFollowInsteadOf() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let repo = folder.appendingPathComponent("repo"), tree = folder.appendingPathComponent("tree")
        _ = try await Git.run(["init", repo.path], in: folder)
        _ = try await Git.run(["-c", "user.name=A", "-c", "user.email=a@example.com", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "1"], in: repo)
        _ = try await Git.run(["worktree", "add", "--detach", tree.path], in: repo)
        try await AccountChoice.save(.account(contoso.id), host: "git.example.com:8443", in: tree)
        #expect(await AccountChoice.load(host: "git.example.com:8443", in: repo) == .account(contoso.id))
        #expect(await AccountChoice.load(host: "git.example.com", in: repo) == nil)
        try await AccountChoice.save(.savedCredentials, host: "git.example.com:8443", in: repo)
        #expect(await AccountChoice.load(host: "git.example.com:8443", in: tree) == .savedCredentials)
        try await AccountChoice.save(nil, host: "git.example.com:8443", in: repo)
        #expect(await AccountChoice.load(host: "git.example.com:8443", in: tree) == nil)

        for (key, value) in [("url.https://github.com/.insteadOf", "gh:"), ("url.git@github.com:.pushInsteadOf", "gh:")] {
            _ = try await Git.run(["config", key, value], in: repo)
        }
        _ = try await Git.run(["remote", "add", "origin", "gh:contoso/app"], in: repo)
        #expect(await RemoteCommand.addresses(of: "origin", push: false, in: repo) == ["https://github.com/contoso/app"])
        #expect(await RemoteCommand.addresses(of: "origin", push: true, in: repo) == ["git@github.com:contoso/app"])
    }

    // MARK: What git gets

    @Test func environmentHasTheHelperAndNoToken() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = HostingAccount(provider: .gitea, host: "git.example.com:8443", username: "me")
        try save(contoso, server)
        let session = try await signIn().session(
            for: ["https://github.com/contoso/app", "https://git.example.com:8443/a/b", "http://github.com/contoso/app"],
            repository: "app", allowsPrompts: false, choice: { _ in nil }
        )
        #expect(session.accounts == ["github.com": contoso, "git.example.com:8443": server])
        #expect(!session.environment.values.contains { $0.contains("token-of") })

        let env = AccountSignIn.environment(for: ["github.com": contoso], helperPath: "/My Cairn's/Cairn", base: ["GIT_CONFIG_COUNT": "2"])
        #expect(env == [
            "GIT_CONFIG_COUNT": "4",
            "GIT_CONFIG_KEY_2": "credential.https://github.com.helper", "GIT_CONFIG_VALUE_2": "",
            "GIT_CONFIG_KEY_3": "credential.https://github.com.helper",
            "GIT_CONFIG_VALUE_3": "!'/My Cairn'\\''s/Cairn' --credential-helper \(contoso.id.uuidString)",
        ])
        #expect(AccountSignIn.environment(for: [:], helperPath: "/Cairn").isEmpty)
    }

    @Test func submodulesOfAnotherOwnerKeepTheirOwnSignIn() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(contoso, fabrikam)
        // Stands for Cairn: answers with the id of the account it was started for.
        let helper = folder.appendingPathComponent("helper")
        try "#!/bin/sh\necho username=$2\necho password=x\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        _ = try await Git.run(["init"], in: folder)
        // Empty first: the login saved on this Mac must not answer.
        _ = try await Git.run(["config", "credential.helper", ""], in: folder)
        _ = try await Git.run(["config", "--add", "credential.helper", "!f() { echo username=git; echo password=x; }; f"], in: folder)
        let signIn = AccountSignIn(store: store, helperPath: helper.path, prompts: nil)
        func session(_ submodules: String..., choice: AccountChoice? = nil) async throws -> AccountSignIn.Session {
            try await signIn.session(
                for: ["https://github.com/contoso/app"], submodules: submodules.map { "https://github.com/\($0)" },
                repository: "app", allowsPrompts: false, choice: { _ in choice }
            )
        }
        func user(_ session: AccountSignIn.Session, _ path: String) async throws -> String? {
            let input = "protocol=https\nhost=github.com\npath=\(path)\n\n"
            return try await Git.run(["credential", "fill"], in: folder, extraEnv: session.environment, input: input)
                .gitLines().first { $0.hasPrefix("username=") }.map { String($0.dropFirst("username=".count)) }
        }
        let same = try await session("contoso/lib")
        #expect(same.accounts == ["github.com": contoso], "the whole host, for Git LFS")
        for choice in [nil, AccountChoice.account(contoso.id)] {
            let mixed = try await session("Fabrikam/lib", "stranger/lib", choice: choice)
            #expect(mixed.accounts == ["github.com/contoso": contoso, "github.com/Fabrikam": fabrikam])
            #expect(try await user(mixed, "contoso/app") == contoso.id.uuidString)
            #expect(try await user(mixed, "Fabrikam/lib.git") == fabrikam.id.uuidString)
            #expect(try await user(mixed, "stranger/lib") == "git")
            func explain(_ path: String) -> AccountSignInError? {
                AccountSignIn.explain(GitError(message: "fatal: repository 'https://github.com/\(path)/' not found: Authentication failed"), in: mixed) as? AccountSignInError
            }
            #expect(explain("Fabrikam/lib")?.account == fabrikam && explain("Fabrikam/lib")?.host == "github.com")
            #expect(explain("stranger/lib")?.reason == .noAccount && explain("stranger/lib")?.account?.organization == "stranger")
        }
        // Several accounts for a submodule: nobody is asked.
        try save(contoso, fabrikam, HostingAccount(provider: .github, organization: "fabrikam", username: "more"))
        #expect(try await session("Fabrikam/lib").accounts == ["github.com/contoso": contoso])
    }

    @Test func submoduleAddressesComeFromTheirFilesAndTheTypedOne() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await Git.run(["init"], in: folder)
        _ = try await Git.run(["config", "url.https://github.com/.insteadOf", "gh:"], in: folder)
        _ = try await Git.run(["config", "submodule.my lib.url", "gh:fabrikam/lib"], in: folder)
        try "[submodule \"my lib\"]\n\tpath = lib\n\turl = gh:fabrikam/lib\n[submodule \"near\"]\n\tpath = near\n\turl = ../near\n"
            .write(to: folder.appendingPathComponent(".gitmodules"), atomically: true, encoding: .utf8)
        #expect(await RemoteCommand.submoduleAddresses(adding: " https://gitlab.com/me/new ", in: folder)
            == ["https://github.com/fabrikam/lib", "https://gitlab.com/me/new"])
    }

    @Test func aPasswordInTheAddressAndSavedCredentialsAreLeftToGit() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(contoso)
        let embedded = try await signIn().session(for: ["https://a:b@github.com/contoso/app"], repository: "", allowsPrompts: true, choice: { _ in nil })
        let chosen = try await signIn().session(for: ["https://github.com/contoso/app"], repository: "", allowsPrompts: true, choice: { _ in .savedCredentials })
        #expect(embedded.environment.isEmpty && chosen.environment.isEmpty)
        // The user wants git to sign in, so its error stays as it is.
        #expect(AccountSignIn.explain(GitError(message: "fatal: Authentication failed for 'https://github.com/'"), in: chosen) is GitError)
    }

    // MARK: Questions

    @Test func severalAccountsAskOnlyWhenTheUserIsThere() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(contoso, contosoToo)
        let address = ["https://github.com/contoso/app"]
        let second = contosoToo
        let asking = signIn(.init(chooseAccount: { _, _, found in found.first { $0.id == second.id } }, explainKeychain: { _ in true }))
        let session = try await asking.session(for: address, repository: "app", allowsPrompts: true, choice: { _ in nil })
        #expect(session.accounts["github.com"] == second && session.answers["github.com"] == .account(second.id))
        await #expect(throws: AccountSignInError.self) {
            _ = try await asking.session(for: address, repository: "app", allowsPrompts: false, choice: { _ in nil })
        }
        let cancelling = signIn(.init(chooseAccount: { _, _, _ in nil }, explainKeychain: { _ in true }))
        await #expect(throws: CancellationError.self) {
            _ = try await cancelling.session(for: address, repository: "app", allowsPrompts: true, choice: { _ in nil })
        }
    }

    @Test func lockedTokensAskOnlyWhenTheUserIsThere() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(contoso)
        tokens.isLocked.withLock { $0 = true }
        let sign = signIn(.init(chooseAccount: { _, _, _ in nil }, explainKeychain: { _ in true }))
        func reason(allowsPrompts: Bool) async -> AccountSignInError.Reason? {
            do {
                _ = try await sign.session(for: ["https://github.com/contoso/app"], repository: "", allowsPrompts: allowsPrompts, choice: { _ in nil })
                return nil
            } catch { return (error as? AccountSignInError)?.reason }
        }
        #expect(await reason(allowsPrompts: false) == .locked)
        tokens.allows.withLock { $0 = false }
        #expect(await reason(allowsPrompts: true) == .locked)
        tokens.allows.withLock { $0 = true }
        #expect(await reason(allowsPrompts: true) == nil)
        try store.deleteToken(for: contoso)
        #expect(await reason(allowsPrompts: true) == .noToken)
    }

    // MARK: Helper

    @Test func helperAnswersOnlyForItsHostOverHTTPS() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let nameless = HostingAccount(provider: .azureDevOps, organization: "Contoso")
        let bitbucket = HostingAccount(provider: .bitbucket, username: "me@example.com")
        try save(contoso, nameless, bitbucket)
        func ask(_ account: HostingAccount, _ input: String, _ operation: String = "get") -> String {
            AccountCredentialHelper.respond(to: operation, account: account.id.uuidString, input: input, store: store)
        }
        let github = "protocol=https\nhost=github.com\n\n"
        #expect(ask(contoso, github) == "username=work\npassword=token-of-work\n")
        #expect(ask(nameless, "protocol=https\nhost=dev.azure.com\nusername=Contoso\n") == "username=Contoso\npassword=token-of-\n")
        #expect(ask(nameless, "protocol=https\nhost=contoso.visualstudio.com\n") == "username=x-access-token\npassword=token-of-\n")
        #expect(ask(bitbucket, "protocol=https\nhost=bitbucket.org\n").hasPrefix("username=x-bitbucket-api-token-auth\n"))
        for bad in ["protocol=http\nhost=github.com\n", "protocol=https\nhost=github.com:8443\n", "protocol=https\nhost=example.com\n", ""] {
            #expect(ask(contoso, bad) == "quit=1\n", "\(bad)")
        }
        for operation in ["store", "erase"] { #expect(ask(contoso, github, operation) == "") }
        #expect(try store.loadToken(for: contoso) == "token-of-work")
        // Removed while git runs.
        #expect(ask(HostingAccount(provider: .github), github) == "quit=1\n")
        tokens.isLocked.withLock { $0 = true }
        #expect(ask(contoso, github) == "quit=1\n")
        #expect(AccountCredentialHelper.invocation(in: ["Cairn", "--credential-helper", "id", "get"])?.operation == "get")
        #expect(AccountCredentialHelper.invocation(in: ["Cairn", "Password for 'https://github.com':"]) == nil)
    }

    // MARK: Errors

    @Test func errorsNameTheAccountOrOfferOne() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(contoso)
        func explain(_ message: String, _ address: String) async throws -> AccountSignInError? {
            let session = try await signIn().session(for: [address], repository: "", allowsPrompts: false, choice: { _ in nil })
            return AccountSignIn.explain(GitError(message: message), in: session) as? AccountSignInError
        }
        let rejected = try #require(try await explain("fatal: Authentication failed for 'https://github.com/contoso/app/'", "https://github.com/contoso/app"))
        #expect(rejected.reason == .rejected && rejected.account == contoso)
        #expect(rejected.description.contains("GitHub didn’t accept the token of GitHub — Contoso (work)"))
        let azure = try #require(try await explain(
            "fatal: unable to update url base from redirection:\n redirect: https://spsprodweu1.vssps.visualstudio.com/_signin?realm=dev.azure.com",
            "https://dev.azure.com/Fabrikam/App/_git/app"
        ))
        #expect(azure.reason == .noAccount && azure.account?.organization == "Fabrikam" && azure.account?.host == "dev.azure.com")
        #expect(azure.description.hasPrefix("fatal: unable"))
        #expect(try await explain("! [rejected] main -> main (non-fast-forward)", "https://github.com/contoso/app") == nil)
    }

    // MARK: Tokens

    @Test func helpNamesThePermissionsAndPageOfEachHost() {
        #expect(HostingAccount.tokenPermissions(for: .azureDevOps).map(\.name) == ["Code (Read & Write)", "Graph (Read)", "Identity (Read)", "Project and Team (Read)", "Work Items (Read & Write)"])
        for provider in HostingAccount.supportedProviders { #expect(!HostingAccount.tokenPermissions(for: provider).isEmpty) }
        func page(_ provider: GitHostingProvider, _ host: String = "", _ organization: String = "") -> String? {
            HostingAccount.tokenPage(for: provider, host: host, organization: organization)?.absoluteString
        }
        #expect(page(.azureDevOps, "", "Contoso") == "https://dev.azure.com/Contoso/_usersSettings/tokens")
        #expect(page(.azureDevOps) == nil)
        #expect(page(.github) == "https://github.com/settings/personal-access-tokens/new")
        #expect(page(.gitea, "git.example.com:8443") == "https://git.example.com:8443/user/settings/applications")
        #expect(page(.gitlab)?.contains("scopes=read_user,write_repository") == true)
        #expect(page(.sourcehut) == nil)
        for provider in HostingAccount.supportedProviders where provider != .azureDevOps { #expect(page(provider) != nil) }
    }

    @Test(arguments: [(200, 200, "can read code. Only"), (200, 401, "Enable Graph (Read)"), (401, 200, "can’t read code. Enable Code (Read & Write)"),
                      (203, 203, "didn’t accept"), (302, 302, "didn’t accept"), (404, 404, "HTTP 404")])
    func azureTestNamesTheMissingPermission(code: Int, graph: Int, text: String) async throws {
        let result = await AccountConnectionTest.run(provider: .azureDevOps, host: "", organization: "Contoso", username: "", token: "t") { request in
            let url = try #require(request.url)
            return (Data(), try #require(HTTPURLResponse(url: url, statusCode: url.host == "dev.azure.com" ? code : graph, httpVersion: nil, headerFields: nil)))
        }
        switch result {
        case .success(let report): #expect(code == 200 && report.message.contains(text), "\(report.message)")
        case .failure(let error): #expect(code != 200 && error.message.contains(text), "\(error)")
        }
    }

    /// `answers` is the status for the end of a path; everything else is accepted.
    private func test(
        _ provider: GitHostingProvider, token: String, scopes: String? = nil, body: String = "{}", repositories: String = "[]", refused: [String: String] = [:]
    ) async throws -> (report: AccountConnectionTest.Report, methods: Set<String>) {
        let methods = OSAllocatedUnfairLock(initialState: Set<String>())
        let report = try await AccountConnectionTest.run(provider: provider, host: "", organization: "", username: "", token: token) { request in
            _ = methods.withLock { $0.insert(request.httpMethod ?? "") }
            let path = request.url!.path
            let refusal = refused.first { path.hasSuffix($0.key) }?.value
            let answer = refusal ?? (path.hasSuffix("/user/repos") ? repositories : body)
            let response = HTTPURLResponse(url: request.url!, statusCode: refusal == nil ? 200 : 403, httpVersion: nil, headerFields: scopes.map { ["X-OAuth-Scopes": $0] })
            return (Data(answer.utf8), try #require(response))
        }.get()
        return (report, methods.withLock { $0 })
    }

    @Test func theScopesOfAClassicTokenTellEveryPermission() async throws {
        let names = HostingAccount.tokenPermissions(for: .github).map(\.name)
        let all = try await test(.github, token: "ghp_x", scopes: "repo, workflow, gist").report
        #expect(names.allSatisfy { all.grants[$0] == .enabled } && all.message.contains("every permission"))
        let some = try await test(.github, token: "ghp_x", scopes: "repo").report
        #expect(names.filter { some.grants[$0] == .missing } == ["Workflows (Read and write)"])
        #expect(some.message == "GitHub accepts this token, but it lacks Workflows (Read and write).")
        let none = try await test(.github, token: "ghp_x", scopes: "").report
        #expect(names.allSatisfy { none.grants[$0] == .missing })
        #expect(try await test(.github, token: "ghp_x", scopes: "public_repo, workflow").report.grants == ["Workflows (Read and write)": .enabled])
        #expect(try await test(.github, token: "ghp_x").report.grants.isEmpty)
    }

    @Test func aFineGrainedTokenIsTriedOnAPrivateRepositoryWithoutWriting() async throws {
        let repositories = #"[{"full_name": "contoso/app", "default_branch": "team/main"}]"#
        let lacks = #"{"message": "Resource not accessible by personal access token"}"#
        let (report, methods) = try await test(
            .github, token: "github_pat_x", repositories: repositories, refused: ["/pulls": lacks, "/commits/team/main/status": #"{"message": "API rate limit exceeded"}"#]
        )
        #expect(report.grants == ["Contents (Read and write)": .readable, "Pull requests (Read and write)": .missing])
        #expect(methods == ["GET"])
        let fine = try await test(.github, token: "github_pat_x", repositories: repositories).report
        #expect(fine.grants["Commit statuses (Read)"] == .enabled && fine.message.contains("Only a push"))
        // Everyone can read a public repository, so it proves nothing.
        #expect(try await test(.github, token: "github_pat_x").report.grants.isEmpty)
        #expect(Set(fine.grants.keys).isSubset(of: HostingAccount.tokenPermissions(for: .github).map(\.name)))
    }

    @Test func aNewTokenIsCheckedBeforeItIsSaved() {
        func step(_ hasNewToken: Bool, _ result: Result<AccountConnectionTest.Report, any Error>?) -> AccountConnectionTest.SaveStep {
            AccountConnectionTest.saveStep(hasNewToken: hasNewToken, result: result)
        }
        #expect(step(true, nil) == .check)
        #expect(step(false, nil) == .save)
        #expect(step(true, .success(.init(message: "", grants: ["a": .enabled, "b": .readable]))) == .save)
        #expect(step(true, .success(.init(message: "", grants: ["a": .enabled, "b": .missing]))) == .saveAnyway)
        #expect(step(true, .failure(GitError(message: "offline"))) == .saveAnyway)
        #expect(step(false, .failure(GitError(message: "offline"))) == .save)
    }

    @Test func gitLabTellsTheScopes() async throws {
        #expect(try await test(.gitlab, token: "x", body: #"{"scopes": ["read_user"]}"#).report.grants == ["write_repository": .missing, "read_user": .enabled])
        #expect(try await test(.gitlab, token: "x", body: #"{"scopes": ["api"]}"#).report.message.contains("every permission"))
        #expect(try await test(.gitlab, token: "x").report.grants.isEmpty)
    }

    @Test(arguments: [(GitHostingProvider.bitbucket, "bitbucket.company.com"), (.azureDevOps, "tfs.company.com")])
    func theTokenOfAnOwnServerIsNotSentToThePublicService(provider: GitHostingProvider, host: String) async {
        let result = await AccountConnectionTest.run(provider: provider, host: host, organization: "Contoso", username: "", token: "t") { request in
            Issue.record("sent to \(request.url?.host() ?? "")")
            throw URLError(.badURL)
        }
        #expect(throws: GitError.self) { try result.get() }
    }

    // MARK: Expiry

    private func expiring(inDays days: Int, from now: Date = .now) -> HostingAccount {
        let date = Calendar.current.date(byAdding: .day, value: days, to: now)!
        return HostingAccount(provider: .azureDevOps, organization: "Contoso", expires: HostingAccount.day(of: date))
    }

    @Test(arguments: [(-1, "Expired"), (0, "Expires today"), (1, "Expires tomorrow"), (5, "Expires in 5 days"), (7, "Expires in 7 days"), (8, nil)])
    func expiryIsShownFromSevenDaysBefore(days: Int, text: String?) {
        // Also just before midnight, and over a change to summer time.
        for now in [Date.now, Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 26, hour: 23, minute: 59))!] {
            #expect(expiring(inDays: days, from: now).expiryText(now: now) == text)
            #expect(expiring(inDays: days, from: now).expiresSoon(now: now) == (days <= 7))
        }
    }

    @Test func warnsOnceADayUntilTheDate() {
        let now = Date.now, today = HostingAccount.day(of: now)
        for (days, warns) in [(-1, false), (0, true), (7, true), (8, false)] {
            #expect(expiring(inDays: days, from: now).shouldWarnExpiry(lastWarned: nil, now: now) == warns, "\(days)")
        }
        let soon = expiring(inDays: 3, from: now)
        #expect(!soon.shouldWarnExpiry(lastWarned: today, now: now))
        #expect(soon.shouldWarnExpiry(lastWarned: "2020-01-01", now: now))
        #expect(!HostingAccount(provider: .github, expires: HostingAccount.neverExpires).shouldWarnExpiry(lastWarned: nil, now: now))
    }

    @Test func noDateAndNeverExpiresDoNotWarn() {
        let none = HostingAccount(provider: .github)
        let never = HostingAccount(provider: .github, expires: HostingAccount.neverExpires)
        let unknown = HostingAccount(provider: .github, expires: "from a later version")
        #expect(none.expiryText() == nil && never.expiryText() == "Never expires" && unknown.expiryText() == nil)
        for account in [none, never, unknown] { #expect(!account.expiresSoon()) }
    }

    @Test func aRefusedTokenSaysWhenItExpired() {
        func message(_ account: HostingAccount) -> String { AccountSignInError(reason: .rejected, account: account, host: "dev.azure.com").description }
        #expect(message(expiring(inDays: -3)).hasPrefix("The token of Azure DevOps — Contoso expired on "))
        #expect(message(expiring(inDays: 3)).contains("may have expired or lack permission"))
        #expect(message(HostingAccount(provider: .github)).contains("may have expired or lack permission"))
    }

    @Test func gitHubAndGitLabTellTheDate() async throws {
        func expires(_ provider: GitHostingProvider, header: String? = nil, body: String = "{}") async throws -> String? {
            try await AccountConnectionTest.run(provider: provider, host: "", organization: "", username: "", token: "t") { request in
                let fields = header.map { ["GitHub-Authentication-Token-Expiration": $0] }
                let answer = request.url?.path.hasSuffix("/personal_access_tokens/self") == true ? body : "{}"
                return (Data(answer.utf8), try #require(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: fields)))
            }.get().expires
        }
        #expect(try await expires(.github, header: "2027-03-01 12:00:00 UTC") == "2027-03-01")
        #expect(try await expires(.github, header: "2027-03-01 12:00:00 +0100") == "2027-03-01")
        #expect(try await expires(.github) == nil)
        #expect(try await expires(.github, header: "soon") == nil)
        #expect(try await expires(.gitlab, body: #"{"expires_at": "2027-03-01"}"#) == "2027-03-01")
        #expect(try await expires(.gitlab, body: #"{"expires_at": null}"#) == nil)
    }

    @Test func backgroundChecksPauseAfterARefusal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-refusal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try await Git.run(["init"], in: folder)
        _ = try await Git.run(["remote", "add", "origin", "https://github.com/contoso/app-\(UUID().uuidString)"], in: folder)
        let store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: OneToken())
        let account = expiring(inDays: 2)
        let gitHub = HostingAccount(provider: .github, expires: account.expires)
        try store.saveAccounts([gitHub])
        try store.saveToken("t", for: gitHub)
        let warned = OSAllocatedUnfairLock(initialState: 0)
        let signIn = AccountSignIn(store: store, helperPath: "/x", prompts: .init(
            chooseAccount: { _, _, _ in nil }, explainKeychain: { _ in false }, warnExpiry: { _ in warned.withLock { $0 += 1 } }
        ))
        /// Whether git ran.
        func run(user: Bool, push: Bool = false, refused: Bool) async -> Bool {
            var ran = false
            _ = try? await RemoteCommand.signedIn(to: "origin", push: push, allowsPrompts: user, in: folder, signIn: signIn) { _ in
                ran = true
                if refused { throw GitError(message: "fatal: Authentication failed for 'https://github.com/'") }
            }
            return ran
        }
        #expect(await run(user: true, push: true, refused: true))
        #expect(await run(user: false, refused: false), "a refused push does not stop reading")
        #expect(await run(user: false, refused: true))
        #expect(await !run(user: false, refused: false), "paused")
        #expect(warned.withLock { $0 } == 0, "the background never warns")
        #expect(await run(user: true, refused: false), "the user can always try")
        #expect(warned.withLock { $0 } == 1)
        #expect(await run(user: false, refused: false), "a success ends the pause")
    }

    /// Keeps tokens in memory.
    private final class OneToken: HostingTokenStorage {
        private let items = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])
        func read(_ key: String, interactive: Bool) throws -> Data? { items.withLock { $0[key] } }
        func write(_ data: Data, for key: String) throws { items.withLock { $0[key] = data } }
        func delete(_ key: String) throws { items.withLock { $0[key] = nil } }
    }

    @Test func theDateIsKeptInTheAccountsFileAndCanBeRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-expiry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: OneToken())
        var account = expiring(inDays: 30)
        try store.saveAccounts([account])
        #expect(try store.loadAccounts() == [account])
        account.expires = nil
        try store.saveAccounts([account])
        #expect(try store.loadAccounts() == [account])
    }
}
