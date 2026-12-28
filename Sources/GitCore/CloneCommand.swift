import Foundation

/// `git clone` (C# `Commands/Clone.cs`, folder naming from `ViewModels/Clone.cs`).
public enum CloneCommand {
    /// shortcut: extra args split on whitespace, no quoting; parse like a shell if users need quoted values.
    public static func args(url: String, localName: String = "", extraArgs: String = "") -> [String] {
        var result = ["clone", "--progress", "--verbose"]
        result += extraArgs.split(whereSeparator: \.isWhitespace).map(String.init)
        result.append(url)
        if !localName.isEmpty { result.append(localName) }
        return result
    }

    /// Folder git creates when no local name is given: last path part without `.git` / `.bundle`.
    public static func defaultFolderName(for url: String) -> String {
        var trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        // C# uses Path.GetFileName; also split on ':' so scp-style `host:repo.git` gives `repo`.
        var name = String(trimmed.split(whereSeparator: { $0 == "/" || $0 == ":" }).last ?? "")
        for ext in [".git", ".bundle"] where name.hasSuffix(ext) {
            name.removeLast(ext.count)
        }
        return name
    }

    /// Clones into `parent/<localName or default>` and returns that folder.
    /// The new repository keeps `account` when Cairn would not find it on its own.
    @discardableResult
    public static func clone(
        url: String,
        into parent: URL,
        localName: String = "",
        extraArgs: String = "",
        account: HostingAccount? = nil,
        signIn: AccountSignIn? = .current,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> URL {
        let folder = localName.isEmpty ? defaultFolderName(for: url) : localName
        let args = args(url: url, localName: localName, extraArgs: extraArgs)
        let target = parent.appendingPathComponent(folder, isDirectory: true).standardizedFileURL
        // The address after `insteadOf`; asks nobody.
        let address = (try? await Git.run(["ls-remote", "--get-url", url], in: parent))?.gitLines().first.map(String.init) ?? url
        guard let signIn, let host = HostingAccount.httpsHost(of: address) else {
            try await Git.runStreaming(args, in: parent, onOutput: onOutput)
            return target
        }
        let session = try await signIn.session(for: [address], repository: folder, allowsPrompts: true, choice: { _ in account.map { .account($0.id) } })
        do {
            try await Git.runStreaming(args, in: parent, extraEnv: session.environment, onOutput: onOutput)
        } catch {
            throw AccountSignIn.explain(error, in: session)
        }
        // The clone is there: at worst the question comes once more.
        for (host, answer) in session.answers { try? await AccountChoice.save(answer, host: host, in: target) }
        if let account, session.accounts[host] == account,
           HostingAccount.match((try? signIn.store.loadAccounts()) ?? [], address: address) != .account(account) {
            try? await AccountChoice.save(.account(account.id), host: host, in: target)
        }
        return target
    }
}
