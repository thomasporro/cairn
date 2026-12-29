import Foundation
import os

/// Which account a repository uses on one host. Kept in its `.git/config` as `cairn.<host>.account`,
/// so worktrees share it. Without a choice the account is found by `HostingAccount.match`.
public enum AccountChoice: Hashable, Sendable {
    case account(UUID)
    /// Git's own credential helper signs in.
    case savedCredentials

    init?(_ value: String) {
        if value == "git" { self = .savedCredentials; return }
        guard let id = UUID(uuidString: value) else { return nil }
        self = .account(id)
    }

    private var value: String {
        switch self {
        case .account(let id): id.uuidString
        case .savedCredentials: "git"
        }
    }

    public static func load(host: String, in repo: URL) async -> AccountChoice? {
        AccountChoice(await GitConfig.get("cairn.\(host).account", scope: .local, in: repo))
    }

    /// nil goes back to Automatic.
    public static func save(_ choice: AccountChoice?, host: String, in repo: URL) async throws {
        try await GitConfig.set("cairn.\(host).account", choice?.value ?? "", scope: .local, in: repo)
    }
}

public enum AccountMatch: Equatable, Sendable {
    case account(HostingAccount)
    /// Nobody can tell which one is right, so the user has to.
    case several([HostingAccount])
    /// Git's own saved credentials.
    case none
}

extension HostingAccount {
    /// `host` or `host:port` of an HTTPS address, nil for every other address.
    public static func httpsHost(of address: String) -> String? {
        guard let parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              parts.host?.isEmpty == false else { return nil }
        return normalizeHost(address)
    }

    /// Whether the token may be sent to `host`.
    public func covers(host: String) -> Bool {
        let own = Self.normalizeHost(self.host), host = Self.normalizeHost(host)
        return own == host || (provider == .azureDevOps && own == "dev.azure.com" && host.hasSuffix(".visualstudio.com"))
    }

    /// The part of an address the account may sign in to when accounts share a host: `github.com/Contoso`.
    func scope(of address: String, host: String) -> String {
        let count = owns(address) && !host.hasSuffix(".visualstudio.com") ? organization.split(separator: "/").count : 1
        let path = URLComponents(string: address)?.percentEncodedPath.split(separator: "/").prefix(max(count, 1)) ?? []
        return ([host] + path.map(String.init)).joined(separator: "/")
    }

    fileprivate func owns(_ address: String) -> Bool {
        let wanted = organization.lowercased().split(separator: "/")
        guard !wanted.isEmpty, let parts = URLComponents(string: address), let host = parts.host?.lowercased() else { return false }
        if host.hasSuffix(".visualstudio.com") { return host == "\(organization.lowercased()).visualstudio.com" }
        return parts.path.lowercased().split(separator: "/").starts(with: wanted)
    }

    /// The account for an HTTPS address: the one chosen for the repository, else the one of its owner,
    /// else one without an owner. An account of another owner is never used on its own.
    public static func match(_ accounts: [HostingAccount], address: String, choice: AccountChoice? = nil) -> AccountMatch {
        guard let host = httpsHost(of: address) else { return .none }
        let onHost = accounts.filter { $0.covers(host: host) }
        switch choice {
        case .savedCredentials: return .none
        // An account that was removed or moved to another host leaves the choice to Automatic.
        case .account(let id): if let chosen = onHost.first(where: { $0.id == id }) { return .account(chosen) }
        case nil: break
        }
        let owners = onHost.filter { $0.owns(address) }
        let left = owners.isEmpty ? onHost.filter { $0.organization.isEmpty } : owners
        return left.count > 1 ? .several(left) : left.first.map(AccountMatch.account) ?? .none
    }
}

/// Signs git in over HTTPS with the accounts from Settings. Git gets a credential helper for the hosts of the
/// remote, which is Cairn itself: it reads the token from the Keychain, so git's arguments and environment only
/// have the account's id.
public struct AccountSignIn: Sendable {
    /// Dialogs for commands the user started.
    public struct Prompts: Sendable {
        /// Which of the accounts to use for a repository. nil cancels the command.
        let chooseAccount: @Sendable (_ repository: String, _ host: String, [HostingAccount]) async -> HostingAccount?
        /// Says that macOS is about to ask for the Keychain. False cancels the command.
        let explainKeychain: @Sendable (HostingAccount) async -> Bool
        /// A command worked with a token that ends within days.
        let warnExpiry: @Sendable (HostingAccount) async -> Void

        public init(
            chooseAccount: @escaping @Sendable (_ repository: String, _ host: String, [HostingAccount]) async -> HostingAccount?,
            explainKeychain: @escaping @Sendable (HostingAccount) async -> Bool,
            warnExpiry: @escaping @Sendable (HostingAccount) async -> Void = { _ in }
        ) {
            self.chooseAccount = chooseAccount
            self.explainKeychain = explainKeychain
            self.warnExpiry = warnExpiry
        }
    }

    let store: HostingAccountStore
    let helperPath: String
    let prompts: Prompts?

    public init(store: HostingAccountStore, helperPath: String, prompts: Prompts?) {
        self.store = store
        self.helperPath = helperPath
        self.prompts = prompts
    }

    /// Set by the app at launch. Without it git signs in on its own.
    public static var current: AccountSignIn? {
        get { box.withLock { $0 } }
        set { box.withLock { $0 = newValue } }
    }
    private static let box = OSAllocatedUnfairLock<AccountSignIn?>(initialState: nil)

    /// Accounts with the addresses that refused them. Background checks leave these alone.
    private static let refusals = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// After a change of accounts or tokens every address is worth another try.
    public static func forgetRefusals() { refusals.withLock { $0 = [] } }

    static func isRefused(_ account: HostingAccount, at addresses: [String]) -> Bool {
        refusals.withLock { $0.contains(key(account, addresses)) }
    }

    static func setRefused(_ refused: Bool, _ account: HostingAccount, at addresses: [String]) {
        refusals.withLock { if refused { $0.insert(key(account, addresses)) } else { $0.remove(key(account, addresses)) } }
    }

    private static func key(_ account: HostingAccount, _ addresses: [String]) -> String {
        ([account.id.uuidString] + addresses).joined(separator: " ")
    }

    /// What one command signs in with.
    struct Session {
        var environment: [String: String] = [:]
        /// By host, or by host and owner (`github.com/Contoso`) when the addresses need several sign-ins on one host.
        var accounts: [String: HostingAccount] = [:]
        /// Answers the user gave just now, by host.
        var answers: [String: AccountChoice] = [:]
        /// Hosts where no account matched, with an address on each.
        var unmatched: [String: String] = [:]
    }

    /// Finds the accounts for `addresses`, and asks the user where Cairn cannot tell.
    /// `submodules` are addresses of other repositories: the choice for this one counts there only for its owner,
    /// and nobody is asked.
    func session(
        for addresses: [String], submodules: [String] = [], repository: String, allowsPrompts: Bool, choice: (String) async -> AccountChoice?
    ) async throws -> Session {
        var session = Session()
        let accounts = try store.loadAccounts()
        var found: [String: [(address: String, account: HostingAccount?)]] = [:]
        for (address, isSubmodule) in addresses.map({ ($0, false) }) + submodules.map({ ($0, true) }) {
            // Git uses a password in the address itself and never asks a helper.
            guard let host = HostingAccount.httpsHost(of: address), URLComponents(string: address)?.password == nil else { continue }
            var chosen = session.answers[host]
            if chosen == nil { chosen = await choice(host) }
            if isSubmodule, case .account(let id) = chosen, let account = accounts.first(where: { $0.id == id }),
               !account.organization.isEmpty, !account.owns(address) {
                chosen = nil
            }
            var account: HostingAccount?
            switch HostingAccount.match(accounts, address: address, choice: chosen) {
            case .none:
                if chosen != .savedCredentials, session.unmatched[host] == nil { session.unmatched[host] = address }
            case .account(let match):
                account = match
            case .several where isSubmodule: break
            case .several(let matches):
                guard allowsPrompts, let prompts else { throw AccountSignInError(reason: .severalAccounts, account: nil, host: host) }
                guard let answer = await prompts.chooseAccount(repository, host, matches) else { throw CancellationError() }
                account = answer
                session.answers[host] = .account(answer.id)
            }
            found[host, default: []].append((address, account))
        }
        for (host, sites) in found {
            // The whole host where one account does it all, because Git LFS asks without the path.
            let isShared = sites.contains { $0.account != sites[0].account }
            for case (let address, let account?) in sites {
                session.accounts[isShared ? account.scope(of: address, host: host) : host] = account
            }
        }
        for (scope, account) in session.accounts { try await checkToken(of: account, host: Self.host(of: scope), allowsPrompts: allowsPrompts) }
        session.environment = Self.environment(for: session.accounts, helperPath: helperPath)
        return session
    }

    /// The host of a key in `Session.accounts`.
    static func host(of scope: String) -> String { String(scope.prefix { $0 != "/" }) }

    /// The token for something the user started in the app itself.
    public func token(of account: HostingAccount) async throws -> String {
        try await checkToken(of: account, host: account.host, allowsPrompts: true)
        return try store.loadToken(for: account) ?? ""
    }

    /// The helper runs without dialogs, so the Keychain has to be open to it before git starts.
    private func checkToken(of account: HostingAccount, host: String, allowsPrompts: Bool) async throws {
        do {
            guard try store.loadToken(for: account)?.isEmpty == false else {
                throw AccountSignInError(reason: .noToken, account: account, host: host)
            }
        } catch let error as KeychainError {
            let locked = AccountSignInError(reason: .locked, account: account, host: host)
            guard error.isAccessDenied else { throw error }
            guard allowsPrompts, let prompts else { throw locked }
            guard await prompts.explainKeychain(account) else { throw CancellationError() }
            let store = store
            await withCheckedContinuation { done in
                // The macOS dialog blocks its thread until it is answered.
                Git.readOnOwnThread {
                    _ = try? store.loadToken(for: account, interactive: true)
                    done.resume()
                }
            }
            // "Allow" was for that one read only; git's helper needs Always Allow.
            guard (try? store.loadToken(for: account))?.isEmpty == false else { throw locked }
        }
    }

    /// Adds to the `GIT_CONFIG_COUNT` settings already in `base`. The empty helper turns off git's others for
    /// that host, so they neither answer first nor save a copy of the token.
    static func environment(
        for accounts: [String: HostingAccount], helperPath: String,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        guard !accounts.isEmpty else { return [:] }
        var env: [String: String] = [:]
        var count = Int(base["GIT_CONFIG_COUNT"] ?? "") ?? 0
        let quoted = helperPath.replacingOccurrences(of: "'", with: "'\\''")
        for (host, account) in accounts.sorted(by: { $0.key < $1.key }) {
            for value in ["", "!'\(quoted)' \(AccountCredentialHelper.flag) \(account.id.uuidString)"] {
                env["GIT_CONFIG_KEY_\(count)"] = "credential.https://\(host).helper"
                env["GIT_CONFIG_VALUE_\(count)"] = value
                count += 1
            }
        }
        env["GIT_CONFIG_COUNT"] = "\(count)"
        return env
    }

    /// Git's words for a failed sign-in, with the account it was for.
    static func explain(_ error: any Error, in session: Session) -> any Error {
        guard let error = error as? GitError, isSignInFailure(error.message) else { return error }
        // `github.com/Contoso` before `github.com`.
        let hosts = session.accounts.keys.sorted { ($1.count, $0) < ($0.count, $1) } + session.unmatched.keys.sorted()
        guard let host = hosts.first(where: { error.message.contains($0) }) ?? hosts.first else { return error }
        if let account = session.accounts[host] {
            let gone = error.message.contains("told us to quit")
            return AccountSignInError(reason: gone ? .noToken : .rejected, account: account, host: Self.host(of: host), detail: error.message)
        }
        guard let address = session.unmatched[host] else { return error }
        let context = GitHostingService.hostingContext(for: address)
        // A self-hosted server Cairn does not recognise by its name: the user picks the service in the sheet.
        let provider = context?.provider ?? .gitea
        guard HostingAccount.supportedProviders.contains(provider) else { return error }
        let azureHost = provider == .azureDevOps ? HostingAccount.defaultHost(for: provider) : host
        let owner = context?.organization ?? URLComponents(string: address)?.path.split(separator: "/").first.map(String.init) ?? ""
        return AccountSignInError(
            reason: .noAccount, account: HostingAccount(provider: provider, host: azureHost, organization: owner),
            host: host, detail: error.message
        )
    }

    static func isSignInFailure(_ message: String) -> Bool {
        [
            "Authentication failed", "could not read Username", "could not read Password", "told us to quit",
            "returned error: 401", "returned error: 403", "Repository not found",
            // Azure DevOps answers an expired token with its sign-in page, and a repository it hides with a code.
            "_signin", "TF401019",
        ].contains { message.localizedCaseInsensitiveContains($0) }
    }
}

public struct AccountSignInError: LocalizedError, CustomStringConvertible, Sendable {
    public enum Reason: Sendable { case rejected, noToken, locked, severalAccounts, noAccount }

    public let reason: Reason
    /// The account that failed. For `noAccount` one to add, which is not saved yet.
    public let account: HostingAccount?
    let host: String
    /// What git said.
    let detail: String

    public init(reason: Reason, account: HostingAccount?, host: String, detail: String = "") {
        self.reason = reason
        self.account = account
        self.host = host
        self.detail = detail
    }

    public var description: String {
        let name = account?.label ?? host
        let service = account.map { HostingAccount.displayName(for: $0.provider) } ?? host
        let text = switch reason {
        case .rejected:
            if let account, let date = account.expiryDate, account.daysToExpiry() ?? 0 < 0 {
                "The token of \(name) expired on \(date.formatted(date: .long, time: .omitted))."
            } else {
                "\(service) didn’t accept the token of \(name). It may have expired or lack permission."
            }
        case .noToken: "There is no access token for \(name)."
        case .locked: "Cairn can’t read the access token of \(name). Try again and choose Always Allow when macOS asks."
        case .severalAccounts: "Several accounts match \(host). Choose one in the repository’s settings."
        // With git's own words when there are any.
        case .noAccount: detail.isEmpty ? "Add an account for \(host) in Settings first." : ""
        }
        return [text, detail].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    public var errorDescription: String? { description }
}

/// Answers git's credential questions, as a process of its own that git starts: `Cairn --credential-helper <account> get`.
public enum AccountCredentialHelper {
    public static let flag = "--credential-helper"

    /// The account and git's operation, when this process was started by git.
    public static func invocation(in arguments: [String]) -> (account: String, operation: String)? {
        guard arguments.count == 4, arguments[1] == flag else { return nil }
        return (arguments[2], arguments[3])
    }

    /// `store` and `erase` do nothing, so a failed push never deletes a token.
    /// Without an answer git must stop: it would open the password dialog, or sign in as someone else.
    public static func respond(to operation: String, account id: String, input: String, store: HostingAccountStore) -> String {
        guard operation == "get" else { return "" }
        let quit = "quit=1\n"
        var fields: [String: String] = [:]
        for line in input.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        guard fields["protocol"] == "https", let host = fields["host"],
              let account = try? store.loadAccounts().first(where: { $0.id.uuidString == id }), account.covers(host: host),
              let token = try? store.loadToken(for: account), !token.isEmpty,
              !token.contains(where: \.isNewline), !account.username.contains(where: \.isNewline) else { return quit }
        return "username=\(username(for: account, asked: fields["username"]))\npassword=\(token)\n"
    }

    private static func username(for account: HostingAccount, asked: String?) -> String {
        // Bitbucket's API wants the email address with a token, but git wants this name.
        if account.provider == .bitbucket, account.username.isEmpty || account.username.contains("@") {
            return "x-bitbucket-api-token-auth"
        }
        if !account.username.isEmpty { return account.username }
        if let asked, !asked.isEmpty { return asked }
        // The hosts look at the token only, but git and some servers refuse an empty name.
        return "x-access-token"
    }
}

extension RemoteCommand {
    /// Runs `body` with the environment git needs to reach `remote`: its SSH key and the account for its address.
    /// nil stands for every remote, for commands that take none, such as `submodule update`. `submodules` are the
    /// addresses of other repositories it reaches.
    static func signedIn<T>(
        to remote: String?, submodules: [String] = [], push: Bool = false, allowsPrompts: Bool = true, in repo: URL,
        signIn: AccountSignIn? = .current, _ body: ([String: String]) async throws -> T
    ) async throws -> T {
        var env = await sshEnvironment(for: remote, in: repo)
        if !allowsPrompts { env.merge(Git.noPrompts) { $1 } }
        let addresses = await addresses(of: remote, push: push, in: repo)
        guard let signIn, let session = try await session(for: addresses, submodules: submodules, allowsPrompts: allowsPrompts, in: repo, signIn: signIn) else {
            return try await body(env)
        }
        let accounts = session.accounts.values
        if !allowsPrompts, let refused = session.accounts.first(where: { AccountSignIn.isRefused($0.value, at: addresses) }) {
            throw AccountSignInError(reason: .rejected, account: refused.value, host: AccountSignIn.host(of: refused.key))
        }
        do {
            let result = try await body(env.merging(session.environment) { $1 })
            for account in accounts {
                AccountSignIn.setRefused(false, account, at: addresses)
                if allowsPrompts, account.expiresSoon() { await signIn.prompts?.warnExpiry(account) }
            }
            return result
        } catch {
            let error = AccountSignIn.explain(error, in: session)
            // A refused push says nothing about reading, which is all the background does.
            if !push, let refused = error as? AccountSignInError, refused.reason == .rejected, let account = refused.account {
                AccountSignIn.setRefused(true, account, at: addresses)
            }
            throw error
        }
    }

    /// nil without an HTTPS address.
    static func session(
        for addresses: [String], submodules: [String] = [], allowsPrompts: Bool, in repo: URL, signIn: AccountSignIn
    ) async throws -> AccountSignIn.Session? {
        guard (addresses + submodules).contains(where: { HostingAccount.httpsHost(of: $0) != nil }) else { return nil }
        let session = try await signIn.session(
            for: addresses, submodules: submodules, repository: repo.lastPathComponent, allowsPrompts: allowsPrompts,
            choice: { await AccountChoice.load(host: $0, in: repo) }
        )
        for (host, answer) in session.answers { try await AccountChoice.save(answer, host: host, in: repo) }
        return session
    }

    /// Settles the accounts of several remotes, so that a cancelled question stops a command before its first step.
    static func prepareSignIn(to remotes: [String], push: Bool, in repo: URL) async throws {
        guard let signIn = AccountSignIn.current else { return }
        for remote in remotes {
            _ = try await session(for: addresses(of: remote, push: push, in: repo), allowsPrompts: true, in: repo, signIn: signIn)
        }
    }

    /// The addresses git really uses, after `insteadOf`.
    static func addresses(of remote: String?, push: Bool, in repo: URL) async -> [String] {
        func lines(_ args: [String]) async -> [String] { (try? await Git.run(args, in: repo))?.gitLines().map(String.init) ?? [] }
        let names = if let remote { [remote] } else { await lines(["remote"]) }
        var all: [String] = []
        for name in names { all += await lines(["remote", "get-url"] + (push ? ["--push"] : []) + ["--all", name]) }
        await SSHAlias.learn(all)
        return all
    }

    /// The addresses of the submodules, after `insteadOf`. A relative one is on the host of the remote, with its account.
    static func submoduleAddresses(adding url: String? = nil, in repo: URL) async -> [String] {
        var urls = url.map { [$0.trimmingCharacters(in: .whitespacesAndNewlines)] } ?? []
        for source in [[], ["-f", ".gitmodules"]] {
            let out = try? await Git.run(["config"] + source + ["-z", "--get-regexp", #"^submodule\..*\.url$"#], in: repo)
            // A name can have spaces; the value starts after the line break.
            urls += (out ?? "").split(separator: "\0").compactMap { $0.split(separator: "\n", maxSplits: 1).last.map(String.init) }
        }
        var all: [String] = []
        for url in Set(urls).sorted() where !url.isEmpty && !url.hasPrefix(".") && !url.hasPrefix("-") {
            all.append((try? await Git.run(["ls-remote", "--get-url", url], in: repo))?.gitLines().first.map(String.init) ?? url)
        }
        return all
    }
}
