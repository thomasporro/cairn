import Foundation
import GitCore
import os

/// Observable app-wide store of configured Git hosting accounts (metadata in JSON, tokens in Keychain).
@Observable @MainActor
final class HostingAccountsModel {
    static let shared = HostingAccountsModel()
    /// Used instead of the Keychain in snapshot and test mode.
    static let testTokens = MemoryTokenStorage()

    enum TokenStatus {
        case saved, missing
        /// The token is there, but macOS wants the user's permission first, as after an update.
        case locked
    }

    let store: HostingAccountStore
    private(set) var accounts: [HostingAccount] = []
    private(set) var tokenStatus: [UUID: TokenStatus] = [:]
    /// Set while `accounts.json` cannot be read. Nothing is saved then.
    private(set) var fileError: String?
    /// Incremented whenever accounts or tokens change so views (like `AuthorAvatarView`) refresh.
    private(set) var revision: Int = 0
    /// The open account sheet in Settings.
    var editor: AccountEditor?

    init(store: HostingAccountStore? = nil) {
        if let store {
            self.store = store
        } else if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            self.store = HostingAccountStore(
                fileURL: dir.appendingPathComponent("Cairn-test-accounts.json"),
                tokenStorage: Self.testTokens
            )
        } else {
            self.store = HostingAccountStore()
        }
        loadAccounts()
    }

    var needsKeychainAccess: Bool { tokenStatus.values.contains(.locked) }

    /// Reads the file and the state of each token again, without a Keychain dialog.
    func refresh() {
        loadAccounts()
        refreshTokenStatus()
    }

    private func loadAccounts() {
        do {
            accounts = try store.loadAccounts()
            fileError = nil
        } catch {
            accounts = []
            fileError = error.localizedDescription
        }
    }

    private func refreshTokenStatus() {
        tokenStatus = Dictionary(uniqueKeysWithValues: accounts.map { account in
            do {
                let token = try store.loadToken(for: account)
                return (account.id, token?.isEmpty == false ? .saved : .missing)
            } catch {
                return (account.id, .locked)
            }
        })
    }

    /// Reads the locked tokens again and lets macOS ask the user. Stops at the first Deny.
    func allowKeychainAccess() async throws {
        let store = store
        let locked = accounts.filter { tokenStatus[$0.id] == .locked }
        defer { notifyChanged() }
        try await Task.detached {
            for account in locked { _ = try store.loadToken(for: account, interactive: true) }
        }.value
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
            try store.saveToken(trimmedToken, for: account)
        }
        do {
            try store.saveAccounts(accounts + [account])
        } catch {
            try? store.deleteToken(for: account)
            throw error
        }
        accounts.append(account)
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
        let token = newToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty || account.keepsToken(provider: provider, host: host) else {
            throw AccountError("Enter the access token for \(updated.host).")
        }
        var changed = accounts
        changed[index] = updated
        try store.saveAccounts(changed)
        accounts = changed
        defer { notifyChanged() }
        if !token.isEmpty {
            try store.saveToken(token, for: updated)
        }
    }

    /// The account stays when its token cannot be removed.
    func delete(_ account: HostingAccount) throws {
        try store.deleteToken(for: account)
        defer { notifyChanged() }
        let remaining = accounts.filter { $0.id != account.id }
        try store.saveAccounts(remaining)
        accounts = remaining
    }

    private func notifyChanged() {
        refreshTokenStatus()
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
            return .failure(AccountError("Enter a Personal Access Token to test."))
        }

        let cred = GitCredentialValue(username: cleanUser, password: cleanToken)
        var request: URLRequest

        switch provider {
        case .azureDevOps:
            guard !cleanOrg.isEmpty else {
                return .failure(AccountError("Enter your Azure DevOps organization name (e.g. Contoso) to test."))
            }
            let encodedOrg = cleanOrg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanOrg
            let urlString = cleanHost.hasSuffix(".visualstudio.com")
                ? "https://\(encodedOrg).vssps.visualstudio.com/_apis/graph/users?api-version=7.1-preview.1"
                : "https://vssps.dev.azure.com/\(encodedOrg)/_apis/graph/users?api-version=7.1-preview.1"
            guard let url = URL(string: urlString) else {
                return .failure(AccountError("Invalid Azure DevOps host or organization."))
            }
            request = URLRequest(url: url)
            request.setValue(cred.basicAuthHeader, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

        case .github:
            let apiBase = cleanHost == "github.com" ? "https://api.github.com" : "https://\(cleanHost)/api/v3"
            guard let url = URL(string: "\(apiBase)/user") else {
                return .failure(AccountError("Invalid GitHub host."))
            }
            request = URLRequest(url: url)
            request.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        case .gitlab:
            guard let url = URL(string: "https://\(cleanHost)/api/v4/user") else {
                return .failure(AccountError("Invalid GitLab host."))
            }
            request = URLRequest(url: url)
            request.setValue(cleanToken, forHTTPHeaderField: "PRIVATE-TOKEN")

        case .bitbucket:
            guard let url = URL(string: "https://api.bitbucket.org/2.0/user") else {
                return .failure(AccountError("Invalid Bitbucket host."))
            }
            request = URLRequest(url: url)
            request.setValue(cred.basicAuthHeader, forHTTPHeaderField: "Authorization")

        case .codeberg, .gitea:
            guard let url = URL(string: "https://\(cleanHost)/api/v1/user") else {
                return .failure(AccountError("Invalid host."))
            }
            request = URLRequest(url: url)
            request.setValue("token \(cleanToken)", forHTTPHeaderField: "Authorization")

        case .gitee:
            guard let encoded = cleanToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://gitee.com/api/v5/user?access_token=\(encoded)") else {
                return .failure(AccountError("Invalid Gitee token."))
            }
            request = URLRequest(url: url)

        case .sourcehut, .awsCodeCommit:
            return .failure(AccountError("Connection test is not supported for this provider."))
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(AccountError("Unexpected server response."))
            }
            if (200..<300).contains(http.statusCode) {
                return .success("Connected successfully (\(HostingAccount.displayName(for: provider))).")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                if provider == .azureDevOps {
                    return .failure(AccountError("Unauthorized (\(http.statusCode)). Make sure the PAT has Graph (Read) and Identity (Read) scopes."))
                }
                return .failure(AccountError("Unauthorized (\(http.statusCode)). Check your token and scopes."))
            }
            return .failure(AccountError("Server returned HTTP \(http.statusCode)."))
        } catch {
            return .failure(AccountError(error.localizedDescription))
        }
    }
}

private struct AccountError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// What the account sheet edits: nil for a new account.
struct AccountEditor: Identifiable {
    let id = UUID()
    let existing: HostingAccount?
}

/// Keeps tokens in memory in snapshot and test mode, so the Keychain is untouched.
final class MemoryTokenStorage: HostingTokenStorage {
    private struct State {
        var items: [String: Data] = [:]
        var isLocked = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// As after an update: only a read that may show a dialog gets through, and it unlocks.
    func lockItems() {
        state.withLock { $0.isLocked = true }
    }

    func read(_ key: String, interactive: Bool) throws -> Data? {
        try state.withLock { state in
            guard let data = state.items[key] else { return nil }
            if state.isLocked {
                guard interactive else { throw KeychainError(status: errSecInteractionNotAllowed) }
                state.isLocked = false
            }
            return data
        }
    }

    func write(_ data: Data, for key: String) throws {
        state.withLock { $0.items[key] = data }
    }

    func delete(_ key: String) throws {
        state.withLock { $0.items[key] = nil }
    }
}
