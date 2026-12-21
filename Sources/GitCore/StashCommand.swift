import Foundation

public struct Stash: Identifiable, Hashable, Sendable {
    public let name: String
    public let sha: String
    public let parents: [String]
    public let date: Date
    public let message: String

    public var id: String { sha }

    public var subject: String {
        message.gitLines().first.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""
    }

    public var untrackedParent: String {
        sha.count == 64 ? TextDiffCommand.emptyTreeSHA256 : TextDiffCommand.emptyTreeSHA1
    }

    public init(name: String, sha: String, parents: [String], date: Date, message: String) {
        self.name = name
        self.sha = sha
        self.parents = parents
        self.date = date
        self.message = message
    }
}

public struct StashFileChange: Identifiable, Hashable, Sendable {
    public let file: FileChange
    public let baseRevision: String
    public let targetRevision: String
    public let isUntracked: Bool

    public var id: String { "\(isUntracked ? "u" : "t"):\(file.path)" }

    public var diffTarget: DiffTarget {
        .revisions(base: baseRevision, target: targetRevision, file: file)
    }

    public init(file: FileChange, baseRevision: String, targetRevision: String, isUntracked: Bool) {
        self.file = file
        self.baseRevision = baseRevision
        self.targetRevision = targetRevision
        self.isUntracked = isUntracked
    }
}

/// Parses `git stash list`, mirrors src/Commands/QueryStashes.cs and StashesPage change loading.
public enum StashList {
    public static let args = [
        "stash", "list", "-z", "--no-show-signature",
        "--format=%H%n%P%n%ct%n%gd%n%B",
    ]

    public static func parse(_ output: String) -> [Stash] {
        output.split(separator: "\0", omittingEmptySubsequences: true).compactMap { rawItem in
            let lines = rawItem.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
            guard lines.count >= 4 else { return nil }
            let sha = String(lines[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sha.isEmpty else { return nil }
            let parentsLine = String(lines[1])
            let parents = parentsLine.count > 6
                ? parentsLine.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                : []
            let timestamp = TimeInterval(lines[2]) ?? 0
            let name = String(lines[3])
            let message = lines.count >= 5
                ? String(lines[4]).trimmingCharacters(in: .newlines)
                : ""
            return Stash(
                name: name,
                sha: sha,
                parents: parents,
                date: Date(timeIntervalSince1970: timestamp),
                message: message
            )
        }
    }

    public static func load(in repo: URL) async throws -> [Stash] {
        let out = try await Git.run(args, in: repo)
        return parse(out)
    }

    public static func loadChanges(for stash: Stash, in repo: URL) async throws -> [StashFileChange] {
        let baseParent = stash.parents.first ?? "\(stash.sha)^"
        let trackedOut = try await Git.run(
            ["diff", "--name-status", "-M", "-z", baseParent, stash.sha, "--"],
            in: repo
        )
        var changes = Diff.parse(trackedOut).map {
            StashFileChange(file: $0, baseRevision: baseParent, targetRevision: stash.sha, isUntracked: false)
        }

        if stash.parents.count >= 3 {
            let untrackedParent = stash.untrackedParent
            let untrackedCommit = stash.parents[2]
            let untrackedOut = try await Git.run(
                ["diff", "--name-status", "-M", "-z", untrackedParent, untrackedCommit, "--"],
                in: repo
            )
            let untracked = Diff.parse(untrackedOut).map {
                StashFileChange(file: $0, baseRevision: untrackedParent, targetRevision: untrackedCommit, isUntracked: true)
            }
            changes.append(contentsOf: untracked)
            changes.sort { $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending }
        }

        return changes
    }
}

public enum StashAfterMode: String, CaseIterable, Identifiable, Sendable {
    case discard
    case keepIndex
    case keepAll

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .discard: "Discard changes"
        case .keepIndex: "Keep staged"
        case .keepAll: "Keep all"
        }
    }

    public var subtitle: String {
        switch self {
        case .discard: "Clean working tree after stashing"
        case .keepIndex: "Keep staged changes (--keep-index)"
        case .keepAll: "Keep staged and unstaged changes"
        }
    }
}

/// Stash commands, mirrors src/Commands/Stash.cs and src/ViewModels/StashChanges.cs.
public enum StashCommand {
    public static func pushArgs(
        message: String = "",
        includeUntracked: Bool = true,
        keepIndex: Bool = false
    ) -> [String] {
        var args = ["stash", "push"]
        if includeUntracked { args.append("--include-untracked") }
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        return args
    }

    public static func pushOnlyStagedArgs(
        message: String = "",
        keepIndex: Bool = false
    ) -> [String] {
        var args = ["stash", "push", "--staged"]
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        return args
    }

    public static func pushPathsArgs(
        message: String = "",
        pathspecFile: String,
        keepIndex: Bool = false
    ) -> [String] {
        var args = [Staging.literal, "stash", "push", "--include-untracked"]
        if keepIndex { args.append("--keep-index") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append("-m")
            args.append(trimmed)
        }
        return args + Staging.pathspecFlags(pathspecFile)
    }

    public static func applyArgs(name: String, restoreIndex: Bool = true) -> [String] {
        var args = ["stash", "apply", "-q"]
        if restoreIndex { args.append("--index") }
        args.append(name)
        return args
    }

    public static func popArgs(name: String) -> [String] {
        ["stash", "pop", "-q", "--index", name]
    }

    public static func dropArgs(name: String) -> [String] {
        ["stash", "drop", "-q", name]
    }

    public static func branchArgs(name: String, branch: String) -> [String] {
        ["stash", "branch", branch, name]
    }

    public static func clearArgs() -> [String] {
        ["stash", "clear"]
    }

    public static func push(
        message: String,
        includeUntracked: Bool,
        onlyStaged: Bool,
        afterMode: StashAfterMode,
        selectedPaths: [String]? = nil,
        in repo: URL
    ) async throws {
        let keepIndex = afterMode == .keepIndex
        let before = try await topStash(in: repo)
        if let paths = selectedPaths, !paths.isEmpty {
            try await Staging.withPathspecFile(paths: paths) { file in
                _ = try await Git.run(pushPathsArgs(message: message, pathspecFile: file, keepIndex: keepIndex), in: repo)
            }
        } else if onlyStaged {
            _ = try await Git.run(pushOnlyStagedArgs(message: message, keepIndex: keepIndex), in: repo)
        } else {
            _ = try await Git.run(pushArgs(message: message, includeUntracked: includeUntracked, keepIndex: keepIndex), in: repo)
        }

        // Git stashes nothing and succeeds when only untracked files changed; applying would bring back an older stash.
        if afterMode == .keepAll, try await topStash(in: repo) != before {
            _ = try await Git.run(applyArgs(name: "stash@{0}", restoreIndex: true), in: repo)
        }
    }

    public static func apply(name: String, restoreIndex: Bool = true, in repo: URL) async throws {
        _ = try await Git.run(applyArgs(name: name, restoreIndex: restoreIndex), in: repo)
    }

    public static func pop(name: String, in repo: URL) async throws {
        _ = try await Git.run(popArgs(name: name), in: repo)
    }

    public static func drop(name: String, in repo: URL) async throws {
        _ = try await Git.run(dropArgs(name: name), in: repo)
    }

    /// Drops `stashes` wherever they are now: the names in a loaded list shift when a stash is pushed or dropped
    /// elsewhere, and would drop another one. Stashes that are already gone are skipped.
    public static func drop(_ stashes: [Stash], in repo: URL) async throws {
        let shas = Set(stashes.map(\.sha))
        // Oldest first, so dropping one does not move the next.
        for stash in try await StashList.load(in: repo).reversed() where shas.contains(stash.sha) {
            try await drop(name: stash.name, in: repo)
        }
    }

    /// Pops `stash` wherever it is now, for the same reason.
    public static func pop(_ stash: Stash, in repo: URL) async throws {
        guard let current = try await StashList.load(in: repo).first(where: { $0.sha == stash.sha }) else {
            throw GitError(message: "This stash no longer exists.")
        }
        try await pop(name: current.name, in: repo)
    }

    public static func createBranch(from name: String, branch: String, in repo: URL) async throws {
        _ = try await Git.run(branchArgs(name: name, branch: branch), in: repo)
    }

    public static func clear(in repo: URL) async throws {
        _ = try await Git.run(clearArgs(), in: repo)
    }

    /// Runs `body` with tracked changes stashed away, then puts them back, also when `body` fails.
    static func withAutoStash(
        _ message: String,
        enabled: Bool,
        in repo: URL,
        _ body: () async throws -> Void
    ) async throws {
        // Untracked files stay in place, so they must not count: `stash push` would stash nothing
        // and the pop would then take an older stash of the user's.
        guard enabled,
              !LocalChanges.parse(try await Git.run(LocalChanges.args(includeUntracked: false), in: repo)).isEmpty
        else { return try await body() }

        let before = try await topStash(in: repo)
        _ = try await Git.run(pushArgs(message: message, includeUntracked: false), in: repo)
        let stashed = try await topStash(in: repo)
        guard stashed != before else { return try await body() }

        do {
            try await body()
        } catch {
            try? await popAutoStash(in: repo)
            throw error
        }
        do {
            try await popAutoStash(in: repo)
        } catch {
            // The command itself worked; git keeps the stash when reapplying it conflicts.
            let unmerged = try? await Git.run(["diff", "--name-only", "--diff-filter=U"], in: repo)
            if let unmerged, !unmerged.isEmpty {
                let head = (try? await Git.run(["rev-parse", "HEAD"], in: repo)) ?? ""
                throw AutoStashConflict(
                    gitMessage: "\(error)",
                    record: StashConflictRecord(stashSHA: stashed.trimmingCharacters(in: .whitespacesAndNewlines),
                                                headSHA: head.trimmingCharacters(in: .whitespacesAndNewlines))
                )
            }
            throw error
        }
    }

    private static func topStash(in repo: URL) async throws -> String {
        try await Git.runCapture(["rev-parse", "-q", "--verify", "refs/stash"], in: repo).stdout
    }

    /// Detached, so cancelling a pull still brings the changes back.
    private static func popAutoStash(in repo: URL) async throws {
        try await Task.detached {
            do {
                try await pop(name: "stash@{0}", in: repo)
            } catch let error as GitError where error.message.contains("without --index") {
                _ = try await Git.run(["stash", "pop", "-q", "stash@{0}"], in: repo)
            }
        }.value
    }
}

/// The command worked, but putting the stashed changes back left conflicts. The stash is kept.
public struct AutoStashConflict: LocalizedError {
    public let gitMessage: String
    /// The kept stash, for a conflict git cannot trace back to it (a file the stash deletes).
    public let record: StashConflictRecord
    public var errorDescription: String? { gitMessage }
}
