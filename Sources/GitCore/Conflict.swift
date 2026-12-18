import Foundation

public enum InProgressOperation: String, Hashable, Sendable {
    case merge
    case rebase
    case cherryPick
    case revert
    case applyPatch

    public var title: String {
        switch self {
        case .merge: "Merge"
        case .rebase: "Rebase"
        case .cherryPick: "Cherry-Pick"
        case .revert: "Revert"
        case .applyPatch: "Apply Patch"
        }
    }

    public var canSkip: Bool {
        self != .merge
    }
}

public struct InProgressState: Hashable, Sendable {
    public let operation: InProgressOperation
    public let headLabel: String
    public let sourceLabel: String

    public init(operation: InProgressOperation, headLabel: String = "", sourceLabel: String = "") {
        self.operation = operation
        self.headLabel = headLabel
        self.sourceLabel = sourceLabel
    }
}

public enum ConflictSide: String, Hashable, Sendable {
    case mine
    case theirs
}

/// What the two sides of a conflict are called. A conflict from a stash calls the branch "Mine"
/// and the user's own changes "Theirs", which invites picking the wrong one.
public struct ConflictSideNames: Equatable, Sendable {
    public let mine: String
    public let theirs: String

    public static let standard = ConflictSideNames(mine: "Mine", theirs: "Theirs")
    public static let stash = ConflictSideNames(mine: "Branch", theirs: "Your Changes")

    public func name(_ side: ConflictSide) -> String { side == .mine ? mine : theirs }
}

public enum ConflictFileState: String, Hashable, Sendable {
    case unknown
    case unmergedText
    case unmergedBinary
    case resolved
}

public enum ConflictError: Error, LocalizedError {
    case missingMergeTool
    case unsupportedCLIMergeTool(String)

    public var errorDescription: String? {
        switch self {
        case .missingMergeTool:
            "No external merge tool is configured. Set one in Settings > Tools or configure git merge.guitool."
        case .unsupportedCLIMergeTool(let name):
            "CLI merge tool \"\(name)\" cannot be launched interactively. Choose a GUI merge tool in Settings > Tools."
        }
    }
}

/// Detects and controls in-progress merge, rebase, cherry-pick, revert, and am operations,
/// mirrors src/ViewModels/InProgressContexts.cs.
public enum InProgressCommand {
    public static func resolveGitDir(in repo: URL) -> URL {
        let dotGit = repo.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
            if isDir.boolValue {
                return dotGit
            }
            if let text = try? String(contentsOf: dotGit, encoding: .utf8),
               text.hasPrefix("gitdir:")
            {
                let rel = text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
                if rel.hasPrefix("/") {
                    return URL(fileURLWithPath: rel)
                }
                return repo.appendingPathComponent(rel).standardizedFileURL
            }
        }
        return dotGit
    }

    /// The folder shared by all worktrees (config, info/exclude, hooks, refs); the git dir itself in a normal clone.
    public static func resolveCommonDir(in repo: URL) -> URL {
        let gitDir = resolveGitDir(in: repo)
        let common = readTrimmed(gitDir.appendingPathComponent("commondir"))
        if common.isEmpty { return gitDir }
        return common.hasPrefix("/")
            ? URL(fileURLWithPath: common)
            : gitDir.appendingPathComponent(common).standardizedFileURL
    }

    /// Whether git left `name` (such as `MERGE_HEAD`) in the git dir.
    static func hasStateFile(_ name: String, in repo: URL) -> Bool {
        FileManager.default.fileExists(atPath: resolveGitDir(in: repo).appendingPathComponent(name).path)
    }

    public static func detect(in repo: URL) -> InProgressState? {
        let gitDir = resolveGitDir(in: repo)
        let fm = FileManager.default

        let rebaseMerge = gitDir.appendingPathComponent("rebase-merge")
        if fm.fileExists(atPath: rebaseMerge.path) {
            let headName = readTrimmed(rebaseMerge.appendingPathComponent("head-name"))
                .replacingOccurrences(of: "refs/heads/", with: "")
                .replacingOccurrences(of: "refs/tags/", with: "")
            let onto = String(readTrimmed(rebaseMerge.appendingPathComponent("onto")).prefix(8))
            return InProgressState(operation: .rebase, headLabel: headName, sourceLabel: onto)
        }

        let rebaseApply = gitDir.appendingPathComponent("rebase-apply")
        if fm.fileExists(atPath: rebaseApply.path) {
            let isApplying = fm.fileExists(atPath: rebaseApply.appendingPathComponent("applying").path)
            if isApplying {
                let next = Int(readTrimmed(rebaseApply.appendingPathComponent("next"))) ?? 0
                let last = Int(readTrimmed(rebaseApply.appendingPathComponent("last"))) ?? 0
                let progress = last > 0 ? "(\(max(0, next - 1))/\(last))" : ""
                return InProgressState(operation: .applyPatch, headLabel: "", sourceLabel: progress)
            }
            let headName = readTrimmed(rebaseApply.appendingPathComponent("head-name"))
                .replacingOccurrences(of: "refs/heads/", with: "")
            return InProgressState(operation: .rebase, headLabel: headName, sourceLabel: "")
        }

        let mergeHead = gitDir.appendingPathComponent("MERGE_HEAD")
        if fm.fileExists(atPath: mergeHead.path) {
            let sha = String(readTrimmed(mergeHead).prefix(8))
            return InProgressState(operation: .merge, headLabel: "HEAD", sourceLabel: sha)
        }

        let cherryPickHead = gitDir.appendingPathComponent("CHERRY_PICK_HEAD")
        if fm.fileExists(atPath: cherryPickHead.path) {
            let sha = String(readTrimmed(cherryPickHead).prefix(8))
            return InProgressState(operation: .cherryPick, headLabel: "HEAD", sourceLabel: sha)
        }

        let revertHead = gitDir.appendingPathComponent("REVERT_HEAD")
        if fm.fileExists(atPath: revertHead.path) {
            let sha = String(readTrimmed(revertHead).prefix(8))
            return InProgressState(operation: .revert, headLabel: "HEAD", sourceLabel: sha)
        }

        return nil
    }

    public static func continueArgs(for operation: InProgressOperation) -> [String] {
        switch operation {
        case .merge: ["-c", "core.editor=true", "merge", "--continue"]
        case .rebase: ["rebase", "--continue"]
        case .cherryPick: ["-c", "core.editor=true", "cherry-pick", "--continue"]
        case .revert: ["-c", "core.editor=true", "revert", "--continue"]
        case .applyPatch: ["am", "--continue"]
        }
    }

    public static func skipArgs(for operation: InProgressOperation) -> [String]? {
        switch operation {
        case .merge: nil
        case .rebase: ["rebase", "--skip"]
        case .cherryPick: ["cherry-pick", "--skip"]
        case .revert: ["revert", "--skip"]
        case .applyPatch: ["am", "--skip"]
        }
    }

    public static func abortArgs(for operation: InProgressOperation) -> [String] {
        switch operation {
        case .merge: ["merge", "--abort"]
        case .rebase: ["rebase", "--abort"]
        case .cherryPick: ["cherry-pick", "--abort"]
        case .revert: ["revert", "--abort"]
        case .applyPatch: ["am", "--abort"]
        }
    }

    public static func continueOperation(_ operation: InProgressOperation, commitMessage: String? = nil, in repo: URL) async throws {
        let mergeMsgFile = resolveGitDir(in: repo).appendingPathComponent("MERGE_MSG")
        let msg = commitMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !msg.isEmpty, FileManager.default.fileExists(atPath: mergeMsgFile.path) {
            try msg.write(to: mergeMsgFile, atomically: true, encoding: .utf8)
        }
        if operation == .rebase {
            return try await InteractiveRebaseCommand.resume(continueArgs(for: operation), messageEdited: !msg.isEmpty, in: repo)
        }
        _ = try await Git.run(continueArgs(for: operation), in: repo, extraEnv: ["GIT_EDITOR": "true"])
    }

    public static func skipOperation(_ operation: InProgressOperation, in repo: URL) async throws {
        guard let args = skipArgs(for: operation) else { return }
        if operation == .rebase {
            return try await InteractiveRebaseCommand.resume(args, messageEdited: false, in: repo)
        }
        _ = try await Git.run(args, in: repo, extraEnv: ["GIT_EDITOR": "true"])
    }

    public static func abortOperation(_ operation: InProgressOperation, in repo: URL) async throws {
        _ = try await Git.run(abortArgs(for: operation), in: repo)
        InteractiveRebaseCommand.cleanUpIfFinished(in: repo)
    }

    private static func readTrimmed(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

/// Conflict file state query, ours/theirs resolution, and external merge tool launcher.
/// Mirrors src/ViewModels/WorkingCopy.cs (UseMine/UseTheirs), QueryConflictFileState.cs, and MergeTool.cs.
public enum ConflictCommand {
    public static func checkoutSideArgs(side: ConflictSide, pathspecFile: String) -> [String] {
        [Staging.literal, "checkout", side == .mine ? "--ours" : "--theirs"] + Staging.pathspecFlags(pathspecFile)
    }

    public static func shouldDeleteOnResolve(reason: ConflictReason, side: ConflictSide) -> Bool {
        switch side {
        case .mine:
            reason == .bothDeleted || reason == .deletedByUs || reason == .addedByThem
        case .theirs:
            reason == .bothDeleted || reason == .deletedByThem || reason == .addedByUs
        }
    }

    public static func resolve(changes: [LocalChange], side: ConflictSide, in repo: URL) async throws {
        var checkoutPaths: [String] = []
        var stagePaths: [String] = []

        for change in changes where change.isConflicted {
            if shouldDeleteOnResolve(reason: change.conflictReason, side: side) {
                try DiscardCommand.removeIfPresent(repo.appendingPathComponent(change.path))
                stagePaths.append(change.path)
            } else {
                checkoutPaths.append(change.path)
            }
        }

        if !checkoutPaths.isEmpty {
            try await Staging.withPathspecFile(paths: checkoutPaths) { file in
                _ = try await Git.run(checkoutSideArgs(side: side, pathspecFile: file), in: repo)
            }
            stagePaths.append(contentsOf: checkoutPaths)
        }

        if !stagePaths.isEmpty {
            try await Staging.withPathspecFile(paths: stagePaths) { file in
                _ = try await Git.run(Staging.stageArgs(pathspecFile: file), in: repo)
            }
        }
    }

    /// Only conflicts with markers in the file can be resolved by editing it; deletions and renames
    /// need a choice of side.
    public static func queryFileState(_ change: LocalChange, in repo: URL) async -> ConflictFileState {
        guard change.conflictReason == .bothAdded || change.conflictReason == .bothModified else { return .unknown }
        let path = change.path
        let args = [Staging.literal, "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--full-index", "--patch", "--", path]
        guard let output = try? await Git.run(args, in: repo) else {
            return .unknown
        }
        return parseFileState(output)
    }

    /// Staging marks a conflict as resolved, so files that still have one are left out.
    public static func stageable(_ changes: [LocalChange], in repo: URL) async -> [LocalChange] {
        var result: [LocalChange] = []
        for change in changes {
            if change.isConflicted {
                guard await queryFileState(change, in: repo) == .resolved else { continue }
            }
            result.append(change)
        }
        return result
    }

    public static func parseFileState(_ diffOutput: String) -> ConflictFileState {
        var markerCount = 0
        for line in diffOutput.gitLines() {
            if line.hasPrefix("Binary files ") {
                return .unmergedBinary
            }
            if line.hasPrefix("++<<<<<<<") || line.hasPrefix("++=======") || line.hasPrefix("++>>>>>>>") {
                markerCount += 1
            }
        }
        return markerCount == 0 ? .resolved : .unmergedText
    }

    public static func mergeToolArgs(path: String, customCommand: String?) -> [String] {
        if let custom = customCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return [
                "-c", "mergetool.cairn.cmd=\(custom)",
                "-c", "mergetool.writeToTemp=true",
                "-c", "mergetool.keepBackup=false",
                "-c", "mergetool.trustExitCode=true",
                "mergetool", "--tool=cairn", "--no-prompt", path,
            ]
        }
        return ["mergetool", "-g", "--no-prompt", path]
    }

    /// The merge tool git is set up with (`merge.guitool`, else `merge.tool`), or "" when there is none.
    public static func configuredMergeTool(in repo: URL) async -> String {
        for key in ["merge.guitool", "merge.tool"] {
            let value = (try? await Git.run(["config", "--get", key], in: repo))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !value.isEmpty { return value }
        }
        return ""
    }

    public static func openExternalMergeTool(path: String, customCommand: String?, in repo: URL) async throws {
        let trimmedCustom = customCommand?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedCustom.isEmpty {
            let configured = await configuredMergeTool(in: repo)
            if configured.isEmpty {
                throw ConflictError.missingMergeTool
            }
            if configured.hasPrefix("vimdiff") || configured.hasPrefix("nvimdiff") {
                throw ConflictError.unsupportedCLIMergeTool(configured)
            }
        }
        _ = try await Git.run(mergeToolArgs(path: path, customCommand: trimmedCustom), in: repo)
    }
}
