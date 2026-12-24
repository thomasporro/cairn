import Foundation
import Security

/// Where secrets are kept: the macOS Keychain, or memory in tests.
public protocol HostingTokenStorage: Sendable {
    /// Returns nil when there is no such item. Throws when there is one that cannot be read.
    func read(_ key: String, interactive: Bool) throws -> Data?
    func write(_ data: Data, for key: String) throws
    func delete(_ key: String) throws
}

/// The tokens of all accounts in one item, each with the host it was saved for.
/// One item because releases are signed ad hoc: after an update macOS asks once per item.
struct HostingTokenVault: Sendable {
    static let itemKey = "access-tokens"

    private struct Entry: Codable, Equatable {
        var host: String
        var token: String
    }

    let storage: any HostingTokenStorage
    let lockURL: URL

    func token(for account: HostingAccount, interactive: Bool) throws -> String? {
        if let entry = try entries(interactive: interactive)[account.id.uuidString] {
            // `accounts.json` is a plain file: a host changed there must not get the token.
            return entry.host == HostingAccount.normalizeHost(account.host) ? entry.token : nil
        }
        // Versions before the shared item kept one item per account.
        guard let old = try storage.read(account.id.uuidString, interactive: interactive),
              let token = String(data: old, encoding: .utf8) else { return nil }
        try? moveOldItem(token, of: account)
        return token
    }

    func save(_ token: String, for account: HostingAccount) throws {
        try withLock {
            var all = try entries(interactive: true)
            all[account.id.uuidString] = Entry(host: HostingAccount.normalizeHost(account.host), token: token)
            try storage.write(JSONEncoder().encode(all), for: Self.itemKey)
        }
        try? storage.delete(account.id.uuidString)
    }

    func delete(for account: HostingAccount) throws {
        try withLock {
            var all = try entries(interactive: true)
            if all.removeValue(forKey: account.id.uuidString) != nil {
                try storage.write(JSONEncoder().encode(all), for: Self.itemKey)
            }
        }
        try storage.delete(account.id.uuidString)
    }

    private func moveOldItem(_ token: String, of account: HostingAccount) throws {
        let key = account.id.uuidString
        try withLock {
            var all = try entries(interactive: false)
            guard all[key] == nil else { return }
            all[key] = Entry(host: HostingAccount.normalizeHost(account.host), token: token)
            try storage.write(JSONEncoder().encode(all), for: Self.itemKey)
            guard try entries(interactive: false) == all else { return }
            try storage.delete(key)
        }
    }

    private func entries(interactive: Bool) throws -> [String: Entry] {
        guard let data = try storage.read(Self.itemKey, interactive: interactive) else { return [:] }
        return try JSONDecoder().decode([String: Entry].self, from: data)
    }

    /// Two processes that change the item at once would each write back what the other has not seen.
    private func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(file) }
        while flock(file, LOCK_EX) != 0 {
            guard errno == EINTR else { throw CocoaError(.fileWriteUnknown) }
        }
        return try body()
    }
}

/// macOS Keychain storage for `HostingAccount` tokens.
public struct KeychainTokenStorage: HostingTokenStorage {
    public let service: String
    /// Whether the Keychain may show a dialog is one setting for the whole process, so reads take turns.
    private static let turn = NSLock()

    public init(service: String = "it.thomasporro.cairn.hosting-accounts") {
        self.service = service
    }

    private func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
    }

    public func read(_ key: String, interactive: Bool) throws -> Data? {
        if interactive {
            Self.turn.lock()
        } else if !Self.turn.lock(before: Date(timeIntervalSinceNow: 0.5)) {
            // A dialog is open: background work must not wait for its answer.
            throw KeychainError(status: errSecInteractionNotAllowed)
        }
        defer { Self.turn.unlock() }
        if !interactive { SecKeychainSetUserInteractionAllowed(false) }
        defer { if !interactive { SecKeychainSetUserInteractionAllowed(true) } }

        var search = query(key)
        search[kSecReturnData] = true
        search[kSecMatchLimit] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return data
    }

    public func write(_ data: Data, for key: String) throws {
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(key).merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

public struct KeychainError: Error, LocalizedError, Sendable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    /// The item is there, but macOS did not let this copy of Cairn read it: after an update, or the user chose Deny.
    public var isAccessDenied: Bool {
        [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled].contains(status)
    }

    public var errorDescription: String? {
        if isAccessDenied { return "Cairn can't read the access token." }
        if let message = SecCopyErrorMessageString(status, nil) as String? {
            return "Keychain error: \(message) (\(status))"
        }
        return "Keychain error (\(status))"
    }
}
