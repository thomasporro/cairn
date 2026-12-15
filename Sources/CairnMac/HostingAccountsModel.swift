import Foundation
import GitCore
import os

/// Observable app-wide store of configured Git hosting accounts (metadata in JSON, tokens in Keychain).
@Observable @MainActor
final class HostingAccountsModel {
    static let shared = HostingAccountsModel()

    let store: HostingAccountStore
    private(set) var accounts: [HostingAccount] = []
    /// Incremented whenever accounts or tokens change so views (like `AuthorAvatarView`) refresh.
    private(set) var revision: Int = 0

    init(store: HostingAccountStore? = nil) {
        if let store {
            self.store = store
        } else if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            self.store = HostingAccountStore(
                fileURL: dir.appendingPathComponent("Cairn-test-accounts.json"),
                tokenStorage: EphemeralTokenStorage()
            )
        } else {
            self.store = HostingAccountStore()
        }
        self.accounts = self.store.loadAccounts()
    }

    func hasToken(for account: HostingAccount) -> Bool {
        guard let token = store.loadToken(for: account.id) else { return false }
        return !token.isEmpty
    }

    func add(
        provider: GitHostingProvider,
        host: String,
        organization: String,
        username: String,
        token: String
    ) throws {
        let account = HostingAccount(
            provider: provider,
            host: host,
            organization: organization,
            username: username
        )
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            try store.saveToken(trimmedToken, for: account.id)
        }
        accounts.append(account)
        try store.saveAccounts(accounts)
        notifyChanged()
    }

    func update(
        _ account: HostingAccount,
        provider: GitHostingProvider,
        host: String,
        organization: String,
        username: String,
        newToken: String?
    ) throws {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let updated = HostingAccount(
            id: account.id,
            provider: provider,
            host: host,
            organization: organization,
            username: username
        )
        if let newToken {
            let trimmed = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                try store.saveToken(trimmed, for: account.id)
            }
        }
        accounts[index] = updated
        try store.saveAccounts(accounts)
        notifyChanged()
    }

    func delete(_ account: HostingAccount) {
        store.deleteToken(for: account.id)
        accounts.removeAll { $0.id == account.id }
        try? store.saveAccounts(accounts)
        notifyChanged()
    }

    private func notifyChanged() {
        revision += 1
        Task {
            await AvatarStore.shared.invalidateCredentialsAndMissingCache()
        }
    }

    /// Tests a token against the hosting service's API without saving it.
    nonisolated static func testConnection(
        provider: GitHostingProvider,
        host: String,
        organization: String,
        username: String,
        token: String
    ) async -> Result<String, Error> {
        let cleanHost = HostingAccount.normalizeHost(host.isEmpty ? HostingAccount.defaultHost(for: provider) : host)
        let cleanOrg = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanToken.isEmpty else {
            return .failure(AccountTestError("Enter a Personal Access Token to test."))
        }

        let cred = GitCredentialValue(username: cleanUser, password: cleanToken)
        var request: URLRequest

        switch provider {
        case .azureDevOps:
            guard !cleanOrg.isEmpty else {
                return .failure(AccountTestError("Enter your Azure DevOps organization name (e.g. Contoso) to test."))
            }
            let encodedOrg = cleanOrg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanOrg
            let urlString = cleanHost.hasSuffix(".visualstudio.com")
                ? "https://\(encodedOrg).vssps.visualstudio.com/_apis/graph/users?api-version=7.1-preview.1"
                : "https://vssps.dev.azure.com/\(encodedOrg)/_apis/graph/users?api-version=7.1-preview.1"
            guard let url = URL(string: urlString) else {
                return .failure(AccountTestError("Invalid Azure DevOps host or organization."))
            }
            request = URLRequest(url: url)
            request.setValue(cred.basicAuthHeader, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

        case .github:
            let apiBase = cleanHost == "github.com" ? "https://api.github.com" : "https://\(cleanHost)/api/v3"
            guard let url = URL(string: "\(apiBase)/user") else {
                return .failure(AccountTestError("Invalid GitHub host."))
            }
            request = URLRequest(url: url)
            request.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        case .gitlab:
            guard let url = URL(string: "https://\(cleanHost)/api/v4/user") else {
                return .failure(AccountTestError("Invalid GitLab host."))
            }
            request = URLRequest(url: url)
            request.setValue(cleanToken, forHTTPHeaderField: "PRIVATE-TOKEN")

        case .bitbucket:
            guard let url = URL(string: "https://api.bitbucket.org/2.0/user") else {
                return .failure(AccountTestError("Invalid Bitbucket host."))
            }
            request = URLRequest(url: url)
            request.setValue(cred.basicAuthHeader, forHTTPHeaderField: "Authorization")

        case .codeberg, .gitea:
            guard let url = URL(string: "https://\(cleanHost)/api/v1/user") else {
                return .failure(AccountTestError("Invalid host."))
            }
            request = URLRequest(url: url)
            request.setValue("token \(cleanToken)", forHTTPHeaderField: "Authorization")

        case .gitee:
            guard let encoded = cleanToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://gitee.com/api/v5/user?access_token=\(encoded)") else {
                return .failure(AccountTestError("Invalid Gitee token."))
            }
            request = URLRequest(url: url)

        case .sourcehut, .awsCodeCommit:
            return .failure(AccountTestError("Connection test is not supported for this provider."))
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(AccountTestError("Unexpected server response."))
            }
            if (200..<300).contains(http.statusCode) {
                return .success("Connected successfully (\(HostingAccount.displayName(for: provider))).")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                if provider == .azureDevOps {
                    return .failure(AccountTestError("Unauthorized (\(http.statusCode)). Make sure the PAT has Graph (Read) and Identity (Read) scopes."))
                }
                return .failure(AccountTestError("Unauthorized (\(http.statusCode)). Check your token and scopes."))
            }
            return .failure(AccountTestError("Server returned HTTP \(http.statusCode)."))
        } catch {
            return .failure(AccountTestError(error.localizedDescription))
        }
    }
}

private struct AccountTestError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Thread-safe in-memory token store used in snapshot/test mode so Keychain is untouched.
private final class EphemeralTokenStorage: HostingTokenStorage {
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
