import Foundation
import Security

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

    /// Providers configurable in Settings > Accounts.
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

/// Abstract secret storage so production uses macOS Keychain while unit tests use an in-memory store.
public protocol HostingTokenStorage: Sendable {
    func loadToken(for accountID: UUID) -> String?
    func saveToken(_ token: String, for accountID: UUID) throws
    func deleteToken(for accountID: UUID)
}

/// macOS Keychain storage for `HostingAccount` tokens.
public struct KeychainTokenStorage: HostingTokenStorage {
    public let service: String

    public init(service: String = "it.thomasporro.cairn.hosting-accounts") {
        self.service = service
    }

    public func loadToken(for accountID: UUID) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: accountID.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func saveToken(_ token: String, for accountID: UUID) throws {
        let data = Data(token.utf8)
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: accountID.uuidString,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            for (k, v) in attributes { addQuery[k] = v }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError(status: addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError(status: updateStatus)
        }
    }

    public func deleteToken(for accountID: UUID) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: accountID.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

public struct KeychainError: Error, LocalizedError, Sendable {
    public let status: OSStatus

    public var errorDescription: String? {
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return "Keychain error: \(message) (\(status))"
        }
        return "Keychain error (\(status))"
    }
}

/// Persists `HostingAccount` metadata to `accounts.json` and tokens to `HostingTokenStorage`.
public struct HostingAccountStore: Sendable {
    public let fileURL: URL
    public let tokenStorage: any HostingTokenStorage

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
        self.tokenStorage = tokenStorage
    }

    public func loadAccounts() -> [HostingAccount] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([HostingAccount].self, from: data)) ?? []
    }

    public func saveAccounts(_ accounts: [HostingAccount]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(accounts).write(to: fileURL, options: .atomic)
    }

    public func loadToken(for accountID: UUID) -> String? {
        tokenStorage.loadToken(for: accountID)
    }

    public func saveToken(_ token: String, for accountID: UUID) throws {
        try tokenStorage.saveToken(token, for: accountID)
    }

    public func deleteToken(for accountID: UUID) {
        tokenStorage.deleteToken(for: accountID)
    }

    /// Resolves the best-matching stored credential for `context` (org-specific match beats host-wide).
    public func credential(for context: GitHostingContext) -> GitCredentialValue? {
        let accounts = loadAccounts()
        let best = accounts
            .map { ($0, $0.matchScore(for: context)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .first?.0
        guard let best, let token = loadToken(for: best.id), !token.isEmpty else {
            return nil
        }
        return GitCredentialValue(username: best.username, password: token)
    }
}
