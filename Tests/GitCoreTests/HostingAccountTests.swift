import Foundation
import GitCore
import os
import Security
import Testing

private final class MockTokenStorage: HostingTokenStorage {
    private let items = OSAllocatedUnfairLock(initialState: [String: Data]())
    /// As after an update: every read without a dialog is refused.
    let isLocked = OSAllocatedUnfairLock(initialState: false)

    var keys: Set<String> { items.withLock { Set($0.keys) } }

    func read(_ key: String, interactive: Bool) throws -> Data? {
        guard let data = items.withLock({ $0[key] }) else { return nil }
        if isLocked.withLock({ $0 }) { throw KeychainError(status: errSecInteractionNotAllowed) }
        return data
    }

    func write(_ data: Data, for key: String) throws {
        items.withLock { $0[key] = data }
    }

    func delete(_ key: String) throws {
        items.withLock { $0[key] = nil }
    }
}

@Suite("HostingAccount")
struct HostingAccountTests {
    @Test("Normalizes hostnames and builds display titles")
    func normalizationAndDisplay() {
        let azure = HostingAccount(
            provider: .azureDevOps,
            host: "https://DEV.AZURE.COM/",
            organization: "Contoso",
            username: "alice@example.com"
        )
        #expect(azure.host == "dev.azure.com")
        #expect(azure.displayTitle == "Azure DevOps — Contoso")
        #expect(azure.displaySubtitle == "dev.azure.com · alice@example.com")

        let selfHostedGitLab = HostingAccount(
            provider: .gitlab,
            host: "gitlab.corp.local"
        )
        #expect(selfHostedGitLab.displayTitle == "GitLab (gitlab.corp.local)")
    }

    @Test("Prefers organization-specific match over host-wide match and supports legacy visualstudio.com")
    func matchScoringAndCredentialLookup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-accounts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tokens = MockTokenStorage()
        let store = HostingAccountStore(
            fileURL: tempDir.appendingPathComponent("accounts.json"),
            tokenStorage: tokens
        )

        let genericAzure = HostingAccount(provider: .azureDevOps, host: "dev.azure.com", username: "generic")
        let orgAzure = HostingAccount(provider: .azureDevOps, host: "dev.azure.com", organization: "Contoso", username: "thomas")
        let otherOrgAzure = HostingAccount(provider: .azureDevOps, host: "dev.azure.com", organization: "OtherOrg", username: "other")

        try store.saveAccounts([genericAzure, orgAzure, otherOrgAzure])
        try store.saveToken("generic-pat", for: genericAzure)
        try store.saveToken("contoso-pat", for: orgAzure)
        try store.saveToken("other-pat", for: otherOrgAzure)

        func credential(_ context: GitHostingContext) -> GitCredentialValue? {
            guard case .account(let account) = store.match(for: context) else { return nil }
            return store.credential(for: account)
        }
        // Exact org match wins over host-wide match
        let contosoCtx = try #require(GitHostingService.hostingContext(for: "git@ssh.dev.azure.com:v3/contoso/App/Repo"))
        let cred1 = try #require(credential(contosoCtx))
        #expect(cred1.username == "thomas")
        #expect(cred1.password == "contoso-pat")

        // Unknown org falls back to host-wide Azure account
        let thirdOrgCtx = try #require(GitHostingService.hostingContext(for: "https://dev.azure.com/ThirdOrg/Proj/_git/Repo"))
        let cred2 = try #require(credential(thirdOrgCtx))
        #expect(cred2.password == "generic-pat")

        // Legacy visualstudio.com matches dev.azure.com account for same org
        let legacyCtx = try #require(GitHostingService.hostingContext(for: "contoso@vs-ssh.visualstudio.com:v3/Contoso/App/Repo"))
        let cred3 = try #require(credential(legacyCtx))
        #expect(cred3.password == "contoso-pat")
    }

    private func withStore(_ body: (HostingAccountStore, MockTokenStorage) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-accounts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tokens = MockTokenStorage()
        try body(HostingAccountStore(fileURL: folder.appendingPathComponent("accounts.json"), tokenStorage: tokens), tokens)
    }

    @Test("The accounts file holds no token and only its owner can read it")
    func fileIsPrivate() throws {
        try withStore { store, _ in
            let account = HostingAccount(provider: .github, username: "alice")
            try store.saveToken("secret-token", for: account)
            for _ in 1...2 {
                try store.saveAccounts([account])
                let mode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
                #expect(mode == 0o600)
            }
            let text = try String(contentsOf: store.fileURL, encoding: .utf8)
            #expect(!text.contains("secret-token"))
            let loaded = try store.loadAccounts()
            #expect(loaded == [account])
        }
    }

    @Test("A file that cannot be read is an error and is never overwritten", arguments: ["{ broken", "{}", #"[{"provider":"github"}]"#, ""])
    func unreadableFileIsKept(text: String) throws {
        try withStore { store, _ in
            try text.write(to: store.fileURL, atomically: true, encoding: .utf8)
            #expect(throws: HostingAccountsFileError.self) { try store.loadAccounts() }
            #expect(throws: HostingAccountsFileError.self) { try store.saveAccounts([HostingAccount(provider: .github)]) }
            #expect(try String(contentsOf: store.fileURL, encoding: .utf8) == text)
        }
    }

    @Test("Services and fields of a newer version survive a save")
    func newerFileIsKept() throws {
        try withStore { store, _ in
            let known = UUID(), unknown = UUID()
            try """
            [{"id":"\(known)","provider":"github","host":"github.com","organization":"","username":"alice","commitEmail":"a@example.com"},
             {"id":"\(unknown)","provider":"futureHost","host":"future.example","extra":{"a":1}}]
            """.write(to: store.fileURL, atomically: true, encoding: .utf8)
            var accounts = try store.loadAccounts()
            #expect(accounts.map(\.id) == [known])
            accounts[0].username = "bob"
            try store.saveAccounts(accounts)
            let text = try String(contentsOf: store.fileURL, encoding: .utf8)
            for kept in ["bob", "a@example.com", "futureHost", unknown.uuidString, "extra"] { #expect(text.contains(kept)) }
            #expect(!text.contains("alice"))
            try store.saveAccounts([])
            let rest = try String(contentsOf: store.fileURL, encoding: .utf8)
            #expect(rest.contains("futureHost") && !rest.contains("bob"))
        }
    }

    @Test("A change keeps what another copy of Cairn saved meanwhile")
    func changesAtOnce() throws {
        try withStore { store, _ in
            let accounts = (0..<40).map { HostingAccount(provider: .github, username: "\($0)") }
            DispatchQueue.concurrentPerform(iterations: accounts.count) { index in
                _ = try? store.changeAccounts { $0.append(accounts[index]) }
            }
            let saved = try store.loadAccounts().map(\.username)
            #expect(Set(saved) == Set(accounts.map(\.username)))
            let left = try store.changeAccounts { $0.removeAll { $0.id == accounts[0].id } }
            #expect(left.count == 39)
        }
    }

    @Test("A token is only given for the host it was saved for")
    func tokenIsBoundToHost() throws {
        try withStore { store, _ in
            var account = HostingAccount(provider: .gitlab, host: "gitlab.example.com")
            try store.saveToken("secret", for: account)
            #expect(try store.loadToken(for: account) == "secret")
            account.host = "evil.example"
            #expect(try store.loadToken(for: account) == nil)
            try store.saveAccounts([account])
            #expect(store.credential(for: account) == nil)
        }
    }

    @Test("A token is not given for a repository on plain http")
    func tokenNeedsHTTPS() throws {
        try withStore { store, _ in
            let account = HostingAccount(provider: .gitlab, host: "gitlab.example.com")
            try store.saveAccounts([account])
            try store.saveToken("secret", for: account)
            for (scheme, expected) in [("https", true), ("http", false)] {
                let url = try #require(URL(string: "\(scheme)://gitlab.example.com/a/b"))
                let context = GitHostingContext(provider: .gitlab, webHost: "gitlab.example.com", webURL: url)
                #expect(store.match(for: context) == (expected ? .account(account) : .none))
            }
        }
    }

    @Test("An edit keeps the token only for the same service and host")
    func editKeepsToken() {
        let account = HostingAccount(provider: .gitlab, host: "gitlab.example.com")
        #expect(account.keepsToken(provider: .gitlab, host: "https://GitLab.example.com/"))
        #expect(!account.keepsToken(provider: .gitlab, host: "other.example.com"))
        #expect(!account.keepsToken(provider: .gitea, host: "gitlab.example.com"))
        #expect(!account.keepsToken(provider: .gitlab, host: ""))
    }

    @Test("Tokens of earlier versions move to the shared item")
    func oldItemsMove() throws {
        try withStore { store, tokens in
            let first = HostingAccount(provider: .github), second = HostingAccount(provider: .gitlab)
            try tokens.write(Data("one".utf8), for: first.id.uuidString)
            try tokens.write(Data("two".utf8), for: second.id.uuidString)
            #expect(try store.loadToken(for: first) == "one")
            #expect(try store.loadToken(for: second) == "two")
            #expect(tokens.keys.count == 1)
            #expect(try store.loadToken(for: first) == "one")
            try store.deleteToken(for: first)
            #expect(try store.loadToken(for: first) == nil)
            #expect(try store.loadToken(for: second) == "two")
        }
    }

    @Test("Tokens that cannot be read are never replaced or taken for missing")
    func lockedTokensAreKept() throws {
        try withStore { store, tokens in
            let account = HostingAccount(provider: .github), other = HostingAccount(provider: .gitlab)
            try store.saveToken("one", for: account)
            tokens.isLocked.withLock { $0 = true }
            let denied = #expect(throws: KeychainError.self) { try store.loadToken(for: account) }
            #expect(denied?.isAccessDenied == true)
            #expect(throws: KeychainError.self) { try store.saveToken("two", for: other) }
            #expect(throws: KeychainError.self) { try store.deleteToken(for: account) }
            tokens.isLocked.withLock { $0 = false }
            #expect(try store.loadToken(for: account) == "one")
        }
    }

    @Test("Saves at the same time lose no token")
    func savesAtOnce() throws {
        try withStore { store, _ in
            let accounts = (0..<40).map { _ in HostingAccount(provider: .github) }
            DispatchQueue.concurrentPerform(iterations: accounts.count) { index in
                try? store.saveToken("token-\(index)", for: accounts[index])
            }
            for (index, account) in accounts.enumerated() {
                let token = try store.loadToken(for: account)
                #expect(token == "token-\(index)")
            }
        }
    }
}
