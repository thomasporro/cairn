import Foundation
import GitCore
import os
import Testing

private final class MockTokenStorage: HostingTokenStorage {
    private let lock = OSAllocatedUnfairLock(initialState: [UUID: String]())

    func loadToken(for accountID: UUID) -> String? {
        lock.withLock { $0[accountID] }
    }

    func saveToken(_ token: String, for accountID: UUID) throws {
        lock.withLock { $0[accountID] = token }
    }

    func deleteToken(for accountID: UUID) {
        _ = lock.withLock { $0.removeValue(forKey: accountID) }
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
        try store.saveToken("generic-pat", for: genericAzure.id)
        try store.saveToken("contoso-pat", for: orgAzure.id)
        try store.saveToken("other-pat", for: otherOrgAzure.id)

        // Exact org match wins over host-wide match
        let contosoCtx = try #require(GitHostingService.hostingContext(for: "git@ssh.dev.azure.com:v3/contoso/App/Repo"))
        let cred1 = try #require(store.credential(for: contosoCtx))
        #expect(cred1.username == "thomas")
        #expect(cred1.password == "contoso-pat")

        // Unknown org falls back to host-wide Azure account
        let thirdOrgCtx = try #require(GitHostingService.hostingContext(for: "https://dev.azure.com/ThirdOrg/Proj/_git/Repo"))
        let cred2 = try #require(store.credential(for: thirdOrgCtx))
        #expect(cred2.password == "generic-pat")

        // Legacy visualstudio.com matches dev.azure.com account for same org
        let legacyCtx = try #require(GitHostingService.hostingContext(for: "contoso@vs-ssh.visualstudio.com:v3/Contoso/App/Repo"))
        let cred3 = try #require(store.credential(for: legacyCtx))
        #expect(cred3.password == "contoso-pat")
    }
}
