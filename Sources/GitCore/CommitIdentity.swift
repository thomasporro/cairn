import Foundation

/// The name and email of new commits: the repository's own, else those of its account, else git's global ones.
/// Name and email are looked up separately. The account's are passed to one git command at a time, never written.
/// shortcut: a global `author.*` or `committer.*` still beats the account; set those too if people use them.
public struct CommitIdentity: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// The repository's config, or a file that `includeIf` adds for it.
        case repository
        case account(HostingAccount)
        /// The global or system config.
        case git
        case missing
    }

    public struct Part: Equatable, Sendable {
        public var value = ""
        public var source = Source.missing
    }

    public var name = Part()
    public var email = Part()
    /// Several accounts with different identities match, so none of them was used.
    public var isAmbiguous = false

    /// Replaces the accounts of the app in tests.
    @TaskLocal static var testAccounts: [HostingAccount]?

    private static var accounts: [HostingAccount] {
        testAccounts ?? (try? AccountSignIn.current?.store.loadAccounts()) ?? []
    }

    // MARK: Lookup

    public static func load(in repo: URL, extraEnv: [String: String] = [:]) async -> CommitIdentity {
        async let here = values(in: repo, extraEnv)
        // Outside of a repository no `includeIf` applies. Git calls its values global, so only the difference tells.
        async let outside = values(in: URL(fileURLWithPath: "/"), extraEnv)
        let (own, global) = await (here, outside)
        var identity = CommitIdentity(name: part("user.name", own, global), email: part("user.email", own, global))
        guard identity.name.source != .repository || identity.email.source != .repository else { return identity }
        switch await match(in: repo) {
        case .none: break
        case .account(let account): identity.use(account)
        case .several(let matches):
            let first = matches[0]
            if matches.allSatisfy({ $0.commitName == first.commitName && $0.commitEmail == first.commitEmail }) {
                identity.use(first)
            } else {
                identity.isAmbiguous = true
            }
        }
        return identity
    }

    private mutating func use(_ account: HostingAccount) {
        if name.source != .repository, let value = account.commitName { name = Part(value: value, source: .account(account)) }
        if email.source != .repository, let value = account.commitEmail { email = Part(value: value, source: .account(account)) }
    }

    private struct Entry: Equatable {
        let scope: String, origin: String, value: String
    }

    /// The value git uses for each key, with where it is from.
    private static func values(in dir: URL, _ extraEnv: [String: String]) async -> [String: Entry] {
        let out = (try? await Git.run(["config", "--list", "-z", "--show-scope", "--show-origin"], in: dir, extraEnv: extraEnv)) ?? ""
        let fields = out.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var values: [String: Entry] = [:]
        for i in stride(from: 0, to: fields.count - 2, by: 3) {
            let pair = fields[i + 2].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            values[pair[0]] = Entry(scope: fields[i], origin: fields[i + 1], value: pair.count > 1 ? pair[1] : "")
        }
        return values
    }

    private static func part(_ key: String, _ own: [String: Entry], _ global: [String: Entry]) -> Part {
        guard let entry = own[key], !entry.value.isEmpty else { return Part() }
        let isGlobal = ["global", "system"].contains(entry.scope) && entry == global[key]
        return Part(value: entry.value, source: isGlobal ? .git : .repository)
    }

    /// The account of the repository. SSH remotes count too.
    private static func match(in repo: URL) async -> AccountMatch {
        let accounts = accounts
        guard accounts.contains(where: \.hasIdentity), let remote = await remote(in: repo),
              let address = await RemoteCommand.addresses(of: remote, push: false, in: repo).first,
              let page = GitHostingService.visitURL(for: address)?.absoluteString,
              let host = HostingAccount.httpsHost(of: page) else { return .none }
        return HostingAccount.match(accounts, address: page, choice: await AccountChoice.load(host: host, in: repo))
    }

    /// The remote of the current branch's upstream, else `origin`, else the only one.
    private static func remote(in repo: URL) async -> String? {
        let remotes = (try? await Git.run(["remote"], in: repo))?.gitLines().map(String.init) ?? []
        guard remotes.count > 1 else { return remotes.first }
        // During a rebase HEAD is on no branch.
        let branch = (try? await Git.run(["symbolic-ref", "-q", "--short", "HEAD"], in: repo))?.trimmingCharacters(in: .newlines)
            ?? InProgressCommand.detect(in: repo)?.headLabel
        if let branch {
            let upstream = await GitConfig.get("branch.\(branch).remote", scope: .local, in: repo)
            if remotes.contains(upstream) { return upstream }
        }
        return remotes.contains("origin") ? "origin" : nil
    }

    // MARK: Git commands

    /// Whether `git <args>` can create a commit or an annotated tag.
    static func isNeeded(for args: [String]) -> Bool {
        var rest = args[...]
        while let first = rest.first, first.hasPrefix("-") { rest = rest.dropFirst(first == "-c" || first == "-C" ? 2 : 1) }
        let words = rest.dropFirst()
        return switch rest.first {
        case "commit", "merge", "pull", "rebase", "cherry-pick", "revert", "am", "flow": true
        case "stash": words.first == "push"
        case "tag": words.contains("-a")
        default: false
        }
    }

    /// Options for `git` that make the account the author. Empty when git finds the right name and email itself.
    static func options(for args: [String], in repo: URL, extraEnv: [String: String]) async -> [String] {
        guard !RecoveryStore.isInternal, isNeeded(for: args), accounts.contains(where: \.hasIdentity) else { return [] }
        let identity = await load(in: repo, extraEnv: extraEnv)
        return [("user.name", identity.name), ("user.email", identity.email)].flatMap { key, part in
            if case .account = part.source { ["-c", "\(key)=\(part.value)"] } else { [String]() }
        }
    }
}
