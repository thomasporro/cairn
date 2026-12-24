import Foundation

/// A configured Git hosting account whose metadata lives in `accounts.json`
/// and whose secret token lives in the macOS Keychain.
public struct HostingAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var provider: GitHostingProvider
    /// Hostname without scheme (e.g. `dev.azure.com`, `github.com`, `gitlab.company.com`).
    public var host: String
    /// Optional organization/workspace filter (primarily for Azure DevOps, e.g. `Contoso`).
    public var organization: String
    /// Optional username or email address.
    public var username: String

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, provider, host, organization, username
    }

    public init(
        id: UUID = UUID(),
        provider: GitHostingProvider,
        host: String? = nil,
        organization: String = "",
        username: String = ""
    ) {
        self.id = id
        self.provider = provider
        let rawHost = (host ?? Self.defaultHost(for: provider)).trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = rawHost.isEmpty ? Self.defaultHost(for: provider) : Self.normalizeHost(rawHost)
        self.organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Providers configurable in Settings > Git.
    public static let supportedProviders: [GitHostingProvider] = [
        .azureDevOps,
        .github,
        .gitlab,
        .bitbucket,
        .codeberg,
        .gitea,
        .gitee,
    ]

    public static func defaultHost(for provider: GitHostingProvider) -> String {
        switch provider {
        case .azureDevOps: "dev.azure.com"
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        case .bitbucket: "bitbucket.org"
        case .codeberg: "codeberg.org"
        case .gitea: "gitea.org"
        case .gitee: "gitee.com"
        case .sourcehut: "git.sr.ht"
        case .awsCodeCommit: "console.aws.amazon.com"
        }
    }

    public static func displayName(for provider: GitHostingProvider) -> String {
        switch provider {
        case .azureDevOps: "Azure DevOps"
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .bitbucket: "Bitbucket"
        case .codeberg: "Codeberg"
        case .gitea: "Gitea / Forgejo"
        case .gitee: "Gitee"
        case .sourcehut: "SourceHut"
        case .awsCodeCommit: "AWS CodeCommit"
        }
    }

    public static func tokenHelp(for provider: GitHostingProvider) -> String {
        switch provider {
        case .azureDevOps:
            "Create a Personal Access Token in Azure DevOps with Graph (Read) and Identity (Read) scopes to load team avatars."
        case .github:
            "Personal Access Token (classic or fine-grained) for GitHub API user/avatar lookups."
        case .gitlab:
            "Personal Access Token with read_user or read_api scope for self-hosted GitLab instances."
        case .bitbucket:
            "App Password or API token for Bitbucket."
        case .codeberg, .gitea:
            "Access Token for private or self-hosted Gitea / Forgejo / Codeberg servers."
        case .gitee:
            "Private token for Gitee API requests."
        case .sourcehut, .awsCodeCommit:
            "Personal Access Token."
        }
    }

    public static func normalizeHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let url = URL(string: value), let host = url.host, !host.isEmpty {
            value = host.lowercased()
        }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Whether the saved token may still be used after an edit: only on the server it was saved for.
    public func keepsToken(provider: GitHostingProvider, host: String) -> Bool {
        let edited = HostingAccount(provider: provider, host: host)
        return edited.provider == self.provider && edited.host == Self.normalizeHost(self.host)
    }

    public var displayTitle: String {
        let providerName = Self.displayName(for: provider)
        if !organization.isEmpty {
            return "\(providerName) — \(organization)"
        }
        if host != Self.defaultHost(for: provider) {
            return "\(providerName) (\(host))"
        }
        return providerName
    }

    public var displaySubtitle: String {
        var parts: [String] = [host]
        if !username.isEmpty {
            parts.append(username)
        }
        return parts.joined(separator: " · ")
    }

    /// Match score against a repository's `GitHostingContext`:
    /// `2` = exact provider + host + organization match, `1` = provider + host match (org-agnostic), `0` = no match.
    public func matchScore(for context: GitHostingContext) -> Int {
        guard provider == context.provider else { return 0 }
        let accountHost = Self.normalizeHost(host)
        let contextHost = Self.normalizeHost(context.webHost)

        // Azure DevOps accepts dev.azure.com accounts for {org}.visualstudio.com when org matches or is empty.
        let hostMatches: Bool = {
            if accountHost == contextHost { return true }
            if provider == .azureDevOps,
               accountHost == "dev.azure.com",
               contextHost.hasSuffix(".visualstudio.com") {
                return true
            }
            return false
        }()
        guard hostMatches else { return 0 }

        if organization.isEmpty {
            return 1
        }
        if let contextOrg = context.organization,
           organization.caseInsensitiveCompare(contextOrg) == .orderedSame {
            return 2
        }
        return 0
    }
}

/// Persists `HostingAccount` metadata to `accounts.json` and tokens to `HostingTokenVault`.
public struct HostingAccountStore: Sendable {
    public let fileURL: URL
    private let vault: HostingTokenVault

    public static var defaultFileURL: URL {
        RecentRepositoryStore.defaultFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("accounts.json")
    }

    public init(
        fileURL: URL = HostingAccountStore.defaultFileURL,
        tokenStorage: any HostingTokenStorage = KeychainTokenStorage()
    ) {
        self.fileURL = fileURL
        self.vault = HostingTokenVault(
            storage: tokenStorage,
            lockURL: fileURL.deletingLastPathComponent().appendingPathComponent("accounts.lock")
        )
    }

    /// Accounts of services this version does not know are left out, and kept by `saveAccounts`.
    /// Throws when the file is there but cannot be read, so that nobody takes it for an empty list.
    public func loadAccounts() throws -> [HostingAccount] {
        try readEntries().compactMap(\.account)
    }

    public func saveAccounts(_ accounts: [HostingAccount]) throws {
        // Another version of Cairn may have written services and fields this one does not know.
        let entries = try readEntries()
        let knownFields = Set(HostingAccount.CodingKeys.allCases.map(\.rawValue))
        var objects: [[String: Any]] = try accounts.map { account in
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(account)) as? [String: Any] ?? [:]
            let old = entries.first { $0.account?.id == account.id }?.object ?? [:]
            return encoded.merging(old.filter { !knownFields.contains($0.key) }) { new, _ in new }
        }
        objects += entries.filter { $0.account == nil }.map(\.object)

        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])
            .write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func readEntries() throws -> [(object: [String: Any], account: HostingAccount?)] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            guard let objects = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [[String: Any]] else {
                throw HostingAccountsFileError()
            }
            return try objects.map { object in
                if let provider = object["provider"] as? String, GitHostingProvider(rawValue: provider) == nil {
                    return (object, nil)
                }
                let data = try JSONSerialization.data(withJSONObject: object)
                return (object, try JSONDecoder().decode(HostingAccount.self, from: data))
            }
        } catch {
            throw HostingAccountsFileError()
        }
    }

    /// `interactive` allows the macOS Keychain dialog: only for something the user started.
    /// Returns nil when there is no token for the account on its present host.
    public func loadToken(for account: HostingAccount, interactive: Bool = false) throws -> String? {
        try vault.token(for: account, interactive: interactive)
    }

    public func saveToken(_ token: String, for account: HostingAccount) throws {
        try vault.save(token, for: account)
    }

    public func deleteToken(for account: HostingAccount) throws {
        try vault.delete(for: account)
    }

    /// Resolves the best-matching stored credential for `context` (org-specific match beats host-wide).
    public func credential(for context: GitHostingContext) -> GitCredentialValue? {
        guard context.webURL.scheme == "https", let accounts = try? loadAccounts() else { return nil }
        let best = accounts
            .map { ($0, $0.matchScore(for: context)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .first?.0
        guard let best, let token = try? loadToken(for: best), !token.isEmpty else {
            return nil
        }
        return GitCredentialValue(username: best.username, password: token)
    }
}

/// `accounts.json` is there but is not a list of accounts. It is never overwritten.
public struct HostingAccountsFileError: Error, LocalizedError, Sendable {
    public var errorDescription: String? { "Cairn can't read the file with your accounts." }
}
