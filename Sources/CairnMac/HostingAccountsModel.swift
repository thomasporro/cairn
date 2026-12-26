import Foundation
import GitCore

/// Observable app-wide store of configured Git hosting accounts (metadata in JSON, tokens in Keychain).
@Observable @MainActor
final class HostingAccountsModel {
    static let shared = HostingAccountsModel()
    /// The folder of the test store in snapshot and test mode, nil in normal use.
    private static let testFolder: URL? = ProcessInfo.processInfo.environment["APP_STORE"].flatMap {
        $0.isEmpty ? nil : URL(fileURLWithPath: $0).deletingLastPathComponent()
    }
    /// Used instead of the Keychain in snapshot and test mode.
    static let testTokens = testFolder.map { TestTokenStorage(folder: $0.appendingPathComponent("Cairn-test-tokens")) }

    /// Also what git's credential helper reads.
    static func defaultStore() -> HostingAccountStore {
        guard let testFolder, let testTokens else { return HostingAccountStore() }
        return HostingAccountStore(fileURL: testFolder.appendingPathComponent("Cairn-test-accounts.json"), tokenStorage: testTokens)
    }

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
    private static let expiryWarningsKey = "cairn.tokenExpiryWarnings"
    /// The day of the last warning for each account.
    private var expiryWarnings: [String: String] = testFolder == nil
        ? UserDefaults.standard.dictionary(forKey: expiryWarningsKey) as? [String: String] ?? [:] : [:]
    /// The open account sheet in Settings.
    var editor: AccountEditor?

    init(store: HostingAccountStore? = nil) {
        self.store = store ?? Self.defaultStore()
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
        token: String,
        expires: String? = nil,
        commitName: String = "",
        commitEmail: String = ""
    ) throws {
        let account = HostingAccount(
            provider: provider,
            host: host,
            organization: organization,
            username: username,
            expires: expires,
            commitName: commitName,
            commitEmail: commitEmail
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
        readExpiry(of: account, token: trimmedToken)
    }

    func update(
        _ account: HostingAccount,
        provider: GitHostingProvider,
        host: String,
        organization: String,
        username: String,
        newToken: String?,
        expires: String? = nil,
        commitName: String = "",
        commitEmail: String = ""
    ) throws {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let updated = HostingAccount(
            id: account.id,
            provider: provider,
            host: host,
            organization: organization,
            username: username,
            expires: expires,
            commitName: commitName,
            commitEmail: commitEmail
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
            readExpiry(of: updated, token: token)
        }
    }

    /// Asks the host for the date of a new token when the user saved without Test Connection.
    private func readExpiry(of account: HostingAccount, token: String) {
        guard Self.testFolder == nil, !token.isEmpty, account.expires == nil, HostingAccount.tellsExpiry(account.provider) else { return }
        Task {
            let result = await AccountConnectionTest.run(
                provider: account.provider, host: account.host, organization: account.organization,
                username: account.username, token: token
            )
            // Unless the account changed meanwhile.
            guard let day = try? result.get().expires, let index = accounts.firstIndex(of: account) else { return }
            var changed = accounts
            changed[index].expires = day
            guard (try? store.saveAccounts(changed)) != nil else { return }
            accounts = changed
        }
    }

    /// Whether to warn about the token now: once a day for each account.
    func shouldWarnExpiry(of account: HostingAccount, now: Date = .now) -> Bool {
        let id = account.id.uuidString, today = HostingAccount.day(of: now)
        // A command just worked, so a date in the past is wrong.
        guard account.expiresSoon(now: now), account.daysToExpiry(now: now) ?? 0 >= 0, expiryWarnings[id] != today else { return false }
        expiryWarnings[id] = today
        if Self.testFolder == nil { UserDefaults.standard.set(expiryWarnings, forKey: Self.expiryWarningsKey) }
        return true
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
        AccountSignIn.forgetRefusals()
        Task {
            await AvatarStore.shared.invalidateCredentialsAndMissingCache()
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
    /// What a new account starts from.
    var draft: HostingAccount?
}

/// Keeps tokens in files next to the test store in snapshot and test mode, so the Keychain is untouched.
/// Files, because git's credential helper is another process.
struct TestTokenStorage: HostingTokenStorage {
    let folder: URL
    private var lock: URL { folder.appendingPathComponent("locked") }

    /// As after an update: only a read that may show a dialog gets through, and it unlocks.
    func lockItems() {
        try? write(Data(), for: "locked")
    }

    func read(_ key: String, interactive: Bool) throws -> Data? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key)) else { return nil }
        if FileManager.default.fileExists(atPath: lock.path) {
            guard interactive else { throw KeychainError(status: errSecInteractionNotAllowed) }
            try FileManager.default.removeItem(at: lock)
        }
        return data
    }

    func write(_ data: Data, for key: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(key), options: .atomic)
    }

    func delete(_ key: String) throws {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(key))
    }
}
