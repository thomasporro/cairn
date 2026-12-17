import Foundation

/// Detailed commit metadata, mirroring `QuerySingleCommit.cs` + `QueryCommitFullMessage.cs`.
public struct CommitDetails: Equatable, Sendable {
    public let sha: String
    public let parents: [String]
    public let refs: [String]
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    public let committerName: String
    public let committerEmail: String
    public let committerDate: Date
    public let subject: String
    public let fullMessage: String

    public var shortSHA: String { String(sha.prefix(10)) }
    public var isCommitterVisible: Bool {
        authorName != committerName || authorEmail != committerEmail || authorDate != committerDate
    }

    /// The message after its first paragraph (git's `%b`), empty for a subject-only commit.
    public var body: String {
        let lines = fullMessage.gitLines(omittingEmpty: false)
        guard let blank = lines.firstIndex(where: { $0.allSatisfy(\.isWhitespace) }) else { return "" }
        return lines[blank...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(
        sha: String,
        parents: [String],
        refs: [String],
        authorName: String,
        authorEmail: String,
        authorDate: Date,
        committerName: String,
        committerEmail: String,
        committerDate: Date,
        subject: String,
        fullMessage: String
    ) {
        self.sha = sha
        self.parents = parents
        self.refs = refs
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.committerName = committerName
        self.committerEmail = committerEmail
        self.committerDate = committerDate
        self.subject = subject
        self.fullMessage = fullMessage
    }
}

public enum CommitDetailCommand {
    public static func singleCommitArgs(for sha: String) -> [String] {
        [
            "show",
            "--no-show-signature",
            "--decorate=full",
            "--format=%H%n%P%n%D%n%aN±%aE%n%at%n%cN±%cE%n%ct%n%s",
            "-s",
            "\(sha)^{commit}",
        ]
    }

    public static func fullMessageArgs(for sha: String) -> [String] {
        [
            "show",
            "--no-show-signature",
            "--format=%B",
            "-s",
            sha,
        ]
    }

    public static func parseSingleCommit(_ output: String, fullMessage: String = "") -> CommitDetails? {
        let lines = output.gitLines(omittingEmpty: false).map(String.init)
        guard lines.count >= 8,
              let authorSeconds = TimeInterval(lines[4]),
              let committerSeconds = TimeInterval(lines[6]) else {
            return nil
        }

        let (authorName, authorEmail) = splitUser(lines[3])
        let (committerName, committerEmail) = splitUser(lines[5])
        let parents = lines[1].split(separator: " ").map(String.init)
        let refs = Log.parseRefs(lines[2])
        let subject = lines[7]
        let trimmedFull = fullMessage.trimmingCharacters(in: .whitespacesAndNewlines)

        return CommitDetails(
            sha: lines[0],
            parents: parents,
            refs: refs,
            authorName: authorName,
            authorEmail: authorEmail,
            authorDate: Date(timeIntervalSince1970: authorSeconds),
            committerName: committerName,
            committerEmail: committerEmail,
            committerDate: Date(timeIntervalSince1970: committerSeconds),
            subject: subject,
            fullMessage: trimmedFull.isEmpty ? subject : trimmedFull
        )
    }

    public static func load(sha: String, in repo: URL) async throws -> CommitDetails? {
        async let metaOut = Git.run(singleCommitArgs(for: sha), in: repo)
        async let messageOut = Git.run(fullMessageArgs(for: sha), in: repo)
        let (meta, message) = try await (metaOut, messageOut)
        return parseSingleCommit(meta, fullMessage: message)
    }

    public static func subjectsArgs(for shas: [String]) -> [String] {
        ["show", "--no-show-signature", "-s", "--format=%H%x00%s"] + shas
    }

    /// Subjects keyed by SHA, for parents that are not in the loaded history page.
    public static func subjects(for shas: [String], in repo: URL) async throws -> [String: String] {
        guard !shas.isEmpty else { return [:] }
        return parseSubjects(try await Git.run(subjectsArgs(for: shas), in: repo))
    }

    public static func parseSubjects(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in output.gitLines() {
            let parts = line.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            result[String(parts[0])] = String(parts[1])
        }
        return result
    }

    private static func splitUser(_ raw: String) -> (name: String, email: String) {
        if let sep = raw.firstIndex(of: "±") {
            let name = String(raw[..<sep])
            let email = String(raw[raw.index(after: sep)...])
            return (name, email)
        }
        return (raw, "")
    }
}

/// Issue tracker rule from local git config or `.issuetracker`, matching `Commands/IssueTracker.cs`.
public struct IssueTrackerRule: Equatable, Hashable, Sendable {
    public let name: String
    public var regexString: String
    public var urlTemplate: String
    public let isShared: Bool

    public init(name: String, regexString: String = "", urlTemplate: String = "", isShared: Bool = false) {
        self.name = name
        self.regexString = regexString
        self.urlTemplate = urlTemplate
        self.isShared = isShared
    }
}

public struct IssueLinkMatch: Equatable, Sendable {
    public let range: Range<String.Index>
    public let text: String
    public let url: URL

    public init(range: Range<String.Index>, text: String, url: URL) {
        self.range = range
        self.text = text
        self.url = url
    }
}

public enum IssueTracker {
    public static func readArgs(repo: URL, isShared: Bool) -> [String] {
        if isShared {
            let path = repo.appendingPathComponent(".issuetracker").path
            return ["config", "-f", path, "-l"]
        }
        return ["config", "--local", "-l"]
    }

    public static func parseConfig(_ output: String, isShared: Bool) -> [IssueTrackerRule] {
        var rules: [IssueTrackerRule] = []
        var indexByName: [String: Int] = [:]

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq])
            let value = String(line[line.index(after: eq)...])

            guard key.hasPrefix("issuetracker.") else { continue }
            let rest = String(key.dropFirst("issuetracker.".count))

            if rest.hasSuffix(".regex") {
                let name = String(rest.dropLast(".regex".count))
                if let idx = indexByName[name] {
                    rules[idx].regexString = value
                } else {
                    indexByName[name] = rules.count
                    rules.append(IssueTrackerRule(name: name, regexString: value, isShared: isShared))
                }
            } else if rest.hasSuffix(".url") {
                let name = String(rest.dropLast(".url".count))
                if let idx = indexByName[name] {
                    rules[idx].urlTemplate = value
                } else {
                    indexByName[name] = rules.count
                    rules.append(IssueTrackerRule(name: name, urlTemplate: value, isShared: isShared))
                }
            }
        }

        return rules
    }

    public static func loadRules(in repo: URL) async -> [IssueTrackerRule] {
        var all: [IssueTrackerRule] = []

        if let localOut = try? await Git.run(readArgs(repo: repo, isShared: false), in: repo) {
            all.append(contentsOf: parseConfig(localOut, isShared: false))
        }

        let sharedFile = repo.appendingPathComponent(".issuetracker")
        if FileManager.default.fileExists(atPath: sharedFile.path),
           let sharedOut = try? await Git.run(readArgs(repo: repo, isShared: true), in: repo) {
            all.append(contentsOf: parseConfig(sharedOut, isShared: true))
        }

        return all
    }

    /// Finds non-overlapping issue tracker link matches across all rules (matching C# `Models/IssueTracker.cs`).
    public static func findLinks(in message: String, rules: [IssueTrackerRule]) -> [IssueLinkMatch] {
        var results: [IssueLinkMatch] = []
        let nsMessage = message as NSString
        let fullRange = NSRange(location: 0, length: nsMessage.length)

        for rule in rules {
            guard !rule.regexString.isEmpty,
                  !rule.urlTemplate.isEmpty,
                  let regex = try? NSRegularExpression(pattern: rule.regexString, options: [.anchorsMatchLines]) else {
                continue
            }

            for match in regex.matches(in: message, options: [], range: fullRange) {
                guard let swiftRange = Range(match.range, in: message) else { continue }
                if results.contains(where: { $0.range.overlaps(swiftRange) }) {
                    continue
                }

                var link = rule.urlTemplate
                if match.numberOfRanges > 1 {
                    for groupIndex in 1..<match.numberOfRanges {
                        let groupNSRange = match.range(at: groupIndex)
                        if groupNSRange.location != NSNotFound,
                           let groupRange = Range(groupNSRange, in: message) {
                            link = link.replacingOccurrences(of: "$\(groupIndex)", with: String(message[groupRange]))
                        }
                    }
                }

                guard let url = URL(string: link) else { continue }
                results.append(IssueLinkMatch(range: swiftRange, text: String(message[swiftRange]), url: url))
            }
        }

        return results.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

/// Branches and tags that contain a commit, mirroring `Commands/QueryRefsContainsCommit.cs`.
public struct ContainingRefs: Equatable, Sendable {
    public var localBranches: [String] = []
    public var remoteBranches: [String] = []
    public var tags: [String] = []

    public var isEmpty: Bool { localBranches.isEmpty && remoteBranches.isEmpty && tags.isEmpty }

    public init() {}

    public init(parsing output: String) {
        for line in output.gitLines() where !line.hasSuffix("/HEAD") {
            if line.hasPrefix("refs/heads/") {
                localBranches.append(String(line.dropFirst(11)))
            } else if line.hasPrefix("refs/remotes/") {
                remoteBranches.append(String(line.dropFirst(13)))
            } else if line.hasPrefix("refs/tags/") {
                tags.append(String(line.dropFirst(10)))
            }
        }
    }

    public static func args(for sha: String) -> [String] {
        ["for-each-ref", "--format=%(refname)", "--contains", sha]
    }

    public static func load(for sha: String, in repo: URL) async throws -> ContainingRefs {
        ContainingRefs(parsing: try await Git.run(args(for: sha), in: repo))
    }
}
