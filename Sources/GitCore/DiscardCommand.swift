import Foundation

/// Discard local changes commands, mirrors src/Commands/Discard.cs, Restore.cs and Clean.cs.
public enum DiscardCommand {
    public static func restoreArgs(pathspecFile: String) -> [String] {
        ["restore", "--progress", "--worktree", "--recurse-submodules", "--pathspec-from-file=\(pathspecFile)"]
    }

    public static func cleanArgs(includeUntracked: Bool, includeIgnored: Bool) -> [String]? {
        switch (includeUntracked, includeIgnored) {
        case (true, true): ["clean", "-qfdx"]
        case (true, false): ["clean", "-qfd"]
        case (false, true): ["clean", "-qfdX"]
        case (false, false): nil
        }
    }

    public static let resetHardArgs = ["reset", "--hard"]

    /// Discards selected unstaged changes: deletes untracked/added files, restores tracked files.
    public static func discard(_ changes: [LocalChange], in repo: URL) async throws {
        var restores: [String] = []

        for change in changes {
            if change.workTree == .untracked || change.workTree == .added {
                let fullURL = repo.appendingPathComponent(change.path)
                if FileManager.default.fileExists(atPath: fullURL.path) {
                    try FileManager.default.removeItem(at: fullURL)
                }
            } else {
                restores.append(change.path)
            }
        }

        if !restores.isEmpty {
            try await Staging.withPathspecFile(paths: restores) { pathspecFile in
                _ = try await Git.run(restoreArgs(pathspecFile: pathspecFile), in: repo)
            }
        }
    }

    /// Discards all local changes in the repository.
    public static func discardAll(
        includeModified: Bool = true,
        includeUntracked: Bool = true,
        includeIgnored: Bool = false,
        in repo: URL
    ) async throws {
        if let clean = cleanArgs(includeUntracked: includeUntracked, includeIgnored: includeIgnored) {
            _ = try await Git.run(clean, in: repo)
        }
        if includeModified {
            _ = try await Git.run(resetHardArgs, in: repo)
        }
    }
}
