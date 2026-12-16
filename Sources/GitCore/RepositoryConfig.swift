import Foundation

/// Per-repository settings kept in `.git/config` (C# `ViewModels/RepositoryConfigure.cs`).
public struct RepositoryConfig: Equatable, Sendable {
    public var userName = ""
    public var userEmail = ""
    // For these switches, nil follows the global setting.
    public var gpgSignCommits: Bool?
    public var gpgSignTags: Bool?
    public var signingKey = ""
    public var httpProxy = ""
    public var pruneOnFetch: Bool?

    public init() {}

    /// Parses `git config --local -l` (keys are lowercase there).
    public static func parse(_ list: String) -> RepositoryConfig {
        var values: [String: String] = [:]
        for line in list.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // A key without `=` means true.
            values[String(parts[0])] = parts.count > 1 ? String(parts[1]) : "true"
        }
        var config = RepositoryConfig()
        config.userName = values["user.name"] ?? ""
        config.userEmail = values["user.email"] ?? ""
        config.gpgSignCommits = values["commit.gpgsign"].map(GitConfig.bool)
        config.gpgSignTags = values["tag.gpgsign"].map(GitConfig.bool)
        config.signingKey = values["user.signingkey"] ?? ""
        config.httpProxy = values["http.proxy"] ?? ""
        config.pruneOnFetch = values["fetch.prune"].map(GitConfig.bool)
        return config
    }

    private var entries: [(String, String)] {
        func text(_ value: Bool?) -> String { value.map { $0 ? "true" : "false" } ?? "" }
        return [("user.name", userName), ("user.email", userEmail),
         ("commit.gpgsign", text(gpgSignCommits)), ("tag.gpgsign", text(gpgSignTags)),
         ("user.signingkey", signingKey), ("http.proxy", httpProxy), ("fetch.prune", text(pruneOnFetch))]
    }

    /// Keys whose value differs from `old`; an empty value means unset (falls back to global config).
    public func changes(from old: RepositoryConfig) -> [(key: String, value: String)] {
        zip(entries, old.entries).compactMap { new, old in
            new.1.trimmingCharacters(in: .whitespaces) == old.1 ? nil : (new.0, new.1)
        }
    }

    public static func load(in repo: URL) async -> RepositoryConfig {
        parse((try? await Git.run(["config", "--local", "-l"], in: repo)) ?? "")
    }

    /// Writes only what changed, like C# `SetIfChangedAsync`.
    public func save(in repo: URL, old: RepositoryConfig) async throws {
        for change in changes(from: old) {
            try await GitConfig.set(change.key, change.value, scope: .local, in: repo)
        }
    }
}

extension IssueTracker {
    public static func addArgs(_ rule: IssueTrackerRule) -> [[String]] {
        [["config", "--local", "issuetracker.\(rule.name).regex", rule.regexString],
         ["config", "--local", "issuetracker.\(rule.name).url", rule.urlTemplate]]
    }

    public static func removeArgs(name: String) -> [String] {
        ["config", "--local", "--remove-section", "issuetracker.\(name)"]
    }

    public static func add(_ rule: IssueTrackerRule, in repo: URL) async throws {
        for args in addArgs(rule) { _ = try await Git.run(args, in: repo) }
    }

    public static func remove(name: String, in repo: URL) async throws {
        _ = try await Git.run(removeArgs(name: name), in: repo)
    }
}

/// A named commit message snippet (C# `Models/CommitTemplate.cs`), saved per repository in the app.
public struct CommitTemplate: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var content: String

    public init(name: String, content: String) {
        self.name = name
        self.content = content
    }

    /// Replaces `${branch_name}`, `${files_num}`, `${files}` and `${pure_files}` (C# `TemplateEngine`).
    /// shortcut: no `${files:N}` slices or `${var/regex/repl}` rewrites; add them if people ask.
    public func apply(branch: String, files: [String]) -> String {
        content
            .replacingOccurrences(of: "${branch_name}", with: branch)
            .replacingOccurrences(of: "${files_num}", with: String(files.count))
            .replacingOccurrences(of: "${files}", with: files.joined(separator: ", "))
            .replacingOccurrences(of: "${pure_files}", with: files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
    }
}
