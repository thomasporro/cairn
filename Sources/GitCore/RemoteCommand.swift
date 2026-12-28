import Foundation

/// Remote URL validation and git remote commands, mirrors src/Models/Remote.cs and src/Commands/Remote.cs.
public enum RemoteCommand {
    private static let namePattern = #"^[A-Za-z0-9_\-\.]+$"#
    private static let httpsPattern = #"^https?://[^/]+/.+[^/\.]$"#
    private static let gitPattern = #"^git://[^/]+/.+[^/\.]$"#
    private static let sshScpPattern = #"^[\w\.\-]+@[\w\.\-]+(\:[0-9]+)?:([a-zA-Z0-9~%][\w\-\./~%]*)?[a-zA-Z0-9](\.git)?$"#
    private static let sshURLPattern = #"^ssh://([\w\.\-]+@)?[\w\.\-]+(\:[0-9]+)?/([a-zA-Z0-9~%][\w\-\./~%]*)?[a-zA-Z0-9](\.git)?$"#

    private static func matches(_ value: String, pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    public static func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == name else { return false }
        return matches(trimmed, pattern: namePattern)
    }

    public static func isSSH(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return matches(trimmed, pattern: sshScpPattern) || matches(trimmed, pattern: sshURLPattern)
    }

    public static func isValidURL(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if matches(trimmed, pattern: httpsPattern)
            || matches(trimmed, pattern: gitPattern)
            || matches(trimmed, pattern: sshScpPattern)
            || matches(trimmed, pattern: sshURLPattern)
        {
            return true
        }
        if trimmed.hasPrefix("file://") || trimmed.hasPrefix("./") || trimmed.hasPrefix("../") {
            return true
        }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir) && isDir.boolValue
    }

    /// The SSH key file SourceGit stores per remote (`remote.<name>.sshkey`), "" when there is none.
    public static func sshKey(for remote: String, in repo: URL) async -> String {
        let out = try? await Git.run(["config", "--get", "remote.\(remote).sshkey"], in: repo)
        return out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// An empty `path` goes back to the default key. `~` is expanded: SourceGit looks the path up as it is.
    static func setSSHKey(_ path: String, for remote: String, in repo: URL) async throws {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        try await GitConfig.set("remote.\(remote).sshkey", (path as NSString).expandingTildeInPath, scope: .local, in: repo)
    }

    /// Remotes left out of background checks and fetches (SourceGit's `remote.<name>.disableautofetch`).
    static func skippingBackgroundFetch(in repo: URL) async -> Set<String> {
        let args = ["config", "--type=bool", "--get-regexp", #"^remote\..*\.disableautofetch$"#]
        // Exit 1 when no remote has the key.
        guard let out = try? await Git.runCapture(args, in: repo), out.exitCode == 0 else { return [] }
        var skipped = Set<String>()
        for line in out.stdout.gitLines() {
            guard let space = line.lastIndex(of: " ") else { continue }
            let name = String(line[..<space].dropFirst("remote.".count).dropLast(".disableautofetch".count))
            // The last value wins, like everywhere in git config.
            if line[space...] == " true" { skipped.insert(name) } else { skipped.remove(name) }
        }
        return skipped
    }

    public static func setSkipsBackgroundFetch(_ skips: Bool, for remote: String, in repo: URL) async throws {
        try await GitConfig.set("remote.\(remote).disableautofetch", skips ? "true" : "false", scope: .local, in: repo)
    }

    /// True for an empty path, which means the default key.
    public static func isValidSSHKey(_ path: String) -> Bool {
        let path = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        if path.isEmpty { return true }
        var isDirectory: ObjCBool = false
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func sshEnvironment(for remote: String?, in repo: URL) async -> [String: String] {
        guard let remote, !remote.isEmpty, ProcessInfo.processInfo.environment["GIT_SSH_COMMAND"] == nil else { return [:] }
        let key = await sshKey(for: remote, in: repo)
        guard !key.isEmpty else { return [:] }
        let quoted = key.replacingOccurrences(of: "'", with: "'\\''")
        return ["GIT_SSH_COMMAND": "ssh -i '\(quoted)' -o AddKeysToAgent=yes"]
    }

    public static func addArgs(name: String, url: String) -> [String] {
        ["remote", "add", name, url]
    }

    public static func deleteArgs(name: String) -> [String] {
        ["remote", "remove", name]
    }

    public static func renameArgs(from: String, to: String) -> [String] {
        ["remote", "rename", from, to]
    }

    public static func pruneArgs(name: String) -> [String] {
        ["remote", "prune", name]
    }

    public static func setURLArgs(name: String, url: String, isDelete: Bool = false, isPush: Bool = false) -> [String] {
        var args = ["remote", "set-url"]
        if isDelete { args.append("--delete") }
        if isPush { args.append("--push") }
        args.append(name)
        args.append(url)
        return args
    }

    public static func add(
        name: String,
        url: String,
        fetch: Bool = true,
        noTags: Bool = false,
        sshKey: String = "",
        in repo: URL
    ) async throws {
        _ = try await Git.run(addArgs(name: name, url: url), in: repo)
        // Before the fetch, which needs it.
        if !sshKey.isEmpty { try await setSSHKey(sshKey, for: name, in: repo) }
        if fetch {
            try await FetchCommand.fetch(remote: name, noTags: noTags, in: repo)
        }
    }

    /// `sshKey` nil leaves the stored key alone.
    public static func edit(
        original: Remote,
        newName: String,
        newURL: String,
        resetPushURL: Bool = true,
        sshKey: String? = nil,
        in repo: URL
    ) async throws {
        var activeName = original.name
        if newName != original.name {
            _ = try await Git.run(renameArgs(from: original.name, to: newName), in: repo)
            activeName = newName
        }
        if newURL != original.url {
            _ = try await Git.run(setURLArgs(name: activeName, url: newURL), in: repo)
        }
        if resetPushURL, let pushURL = original.pushURL, !pushURL.isEmpty {
            _ = try await Git.run(setURLArgs(name: activeName, url: pushURL, isDelete: true, isPush: true), in: repo)
        }
        if let sshKey { try await setSSHKey(sshKey, for: activeName, in: repo) }
    }

    public static func delete(name: String, in repo: URL) async throws {
        _ = try await Git.run(deleteArgs(name: name), in: repo)
    }

    /// Returns how many remote-tracking branches were removed.
    @discardableResult
    public static func prune(name: String, in repo: URL) async throws -> Int {
        let output = try await signedIn(to: name, in: repo) { env in
            try await Git.run(pruneArgs(name: name), in: repo, extraEnv: env)
        }
        return output.split(whereSeparator: \.isNewline).count { $0.hasPrefix(" * [pruned] ") }
    }
}
