import Foundation

/// A configured Git hosting account whose metadata lives in `accounts.json`
/// and whose secret token lives in the macOS Keychain.
public struct HostingAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var provider: GitHostingProvider
    /// Hostname without scheme (e.g. `dev.azure.com`, `github.com`, `gitlab.company.com`).
    public var host: String
    /// Optional owner of the repositories it is for: an organization, group or user, e.g. `Contoso`.
    public var organization: String
    /// Optional username or email address.
    public var username: String
    /// The last day of the token, such as `2027-03-01`, or `neverExpires`. nil when nobody said.
    public var expires: String?
    /// Who commits to its repositories. nil leaves it to git.
    public var commitName: String?
    public var commitEmail: String?

    var hasIdentity: Bool { commitName != nil || commitEmail != nil }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, provider, host, organization, username, expires, commitName, commitEmail
    }

    public init(
        id: UUID = UUID(),
        provider: GitHostingProvider,
        host: String? = nil,
        organization: String = "",
        username: String = "",
        expires: String? = nil,
        commitName: String = "",
        commitEmail: String = ""
    ) {
        self.id = id
        self.provider = provider
        let rawHost = (host ?? Self.defaultHost(for: provider)).trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = rawHost.isEmpty ? Self.defaultHost(for: provider) : Self.normalizeHost(rawHost)
        self.organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expires = expires
        let name = commitName.trimmingCharacters(in: .whitespacesAndNewlines), email = commitEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        self.commitName = name.isEmpty ? nil : name
        self.commitEmail = email.isEmpty ? nil : email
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

    /// One permission of a token, spelled as on the host's page, and what Cairn needs it for.
    public struct TokenPermission: Hashable, Sendable {
        public let name: String
        public let purpose: String
    }

    /// Which permissions to enable. A token with more than these also works, but is worth more to a thief.
    public static func tokenPermissions(for provider: GitHostingProvider) -> [TokenPermission] {
        let list: [(String, String)] = switch provider {
        case .azureDevOps:
            [("Code (Read & Write)", "Fetch, push and pull requests"), ("Graph (Read)", "Avatars"), ("Identity (Read)", "Avatars"),
             ("Project and Team (Read)", "Choose reviewers"), ("Work Items (Read & Write)", "Linked work items and labels")]
        case .github:
            [("Contents (Read and write)", "Fetch, push and merge"), ("Workflows (Read and write)", "Push GitHub Actions files"),
             ("Pull requests (Read and write)", "Pull requests"), ("Commit statuses (Read)", "Checks of a pull request")]
        case .gitlab:
            [("write_repository", "Fetch and push"), ("read_user", "Test Connection and avatars")]
        case .bitbucket:
            [("read:repository:bitbucket", "Fetch"), ("write:repository:bitbucket", "Push"), ("read:user:bitbucket", "Test Connection")]
        case .codeberg, .gitea:
            [("repository (Read and Write)", "Fetch and push"), ("user (Read)", "Test Connection and avatars")]
        case .gitee:
            [("projects", "Fetch and push"), ("user_info", "Test Connection and avatars")]
        case .sourcehut, .awsCodeCommit: []
        }
        return list.map { TokenPermission(name: $0.0, purpose: $0.1) }
    }

    /// What else to know when creating the token.
    public static func tokenNote(for provider: GitHostingProvider) -> String? {
        switch provider {
        case .github: "Choose which repositories it may use. For a classic token: repo and workflow."
        case .bitbucket: "Create an API token. Username is your Atlassian email."
        default: nil
        }
    }

    /// Where the host creates tokens. nil without a known page, or while the Azure DevOps organization is missing.
    public static func tokenPage(for provider: GitHostingProvider, host: String, organization: String) -> URL? {
        let host = normalizeHost(host.isEmpty ? defaultHost(for: provider) : host)
        var page = URLComponents(string: "https://\(host)")
        switch provider {
        case .azureDevOps:
            let organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
            let isOwnHost = host.hasSuffix(".visualstudio.com")
            guard isOwnHost || !organization.isEmpty else { return nil }
            page?.path = (isOwnHost ? "" : "/\(organization)") + "/_usersSettings/tokens"
        case .github: page?.path = "/settings/personal-access-tokens/new"
        case .gitlab:
            page?.path = "/-/user_settings/personal_access_tokens"
            page?.queryItems = [.init(name: "name", value: "Cairn"), .init(name: "scopes", value: "read_user,write_repository")]
        case .bitbucket:
            guard host == defaultHost(for: .bitbucket) else { return nil }
            return URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")
        case .codeberg, .gitea: page?.path = "/user/settings/applications"
        case .gitee: page?.path = "/profile/personal_access_tokens"
        case .sourcehut, .awsCodeCommit: return nil
        }
        return page?.url
    }

    /// Where GitHub answers the REST API: github.com, or a GitHub Enterprise server.
    static func gitHubAPI(host: String) -> String { host == "github.com" ? "https://api.github.com" : "https://\(host)/api/v3" }

    /// `host`, or `host:port` for a port other than 443, from whatever the user typed or git reports.
    public static func normalizeHost(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let parts = URLComponents(string: value.contains("://") ? value : "https://\(value)"),
              let host = parts.host, !host.isEmpty else { return value }
        guard let port = parts.port, port != 443 else { return host }
        return "\(host):\(port)"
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

    /// Tells accounts of one service apart.
    public var label: String { username.isEmpty ? displayTitle : "\(displayTitle) (\(username))" }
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

    /// Changes the list as it is in the file now: another copy of Cairn may have saved an account meanwhile.
    /// `change` must not save tokens, which take the same lock.
    public func changeAccounts(_ change: (inout [HostingAccount]) -> Void) throws -> [HostingAccount] {
        try vault.withLock {
            var accounts = try loadAccounts()
            change(&accounts)
            try saveAccounts(accounts)
            return accounts
        }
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

    /// The account for the web address of a repository; `.none` when the accounts cannot be read.
    public func match(for context: GitHostingContext, choice: AccountChoice? = nil) -> AccountMatch {
        HostingAccount.match((try? loadAccounts()) ?? [], address: context.webURL.absoluteString, choice: choice)
    }

    public func credential(for account: HostingAccount) -> GitCredentialValue? {
        guard let token = try? loadToken(for: account), !token.isEmpty else { return nil }
        return GitCredentialValue(username: account.username, password: token)
    }
}

/// `accounts.json` is there but is not a list of accounts. It is never overwritten.
public struct HostingAccountsFileError: Error, LocalizedError, Sendable {
    public var errorDescription: String? { "Cairn can't read the file with your accounts." }
}
