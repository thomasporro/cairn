import Foundation

/// Cherry-pick command, mirrors src/Commands/CherryPick.cs and src/ViewModels/CherryPick.cs.
public enum CherryPickCommand {
    public static func args(
        commits: [String],
        noCommit: Bool = false,
        appendSourceToMessage: Bool = true,
        mainline: Int? = nil
    ) -> [String] {
        var result = ["cherry-pick"]
        if noCommit { result.append("-n") }
        if appendSourceToMessage { result.append("-x") }
        if let mainline, mainline >= 1 {
            result.append("-m")
            result.append("\(mainline)")
        }
        result.append(contentsOf: commits)
        return result
    }

    public static func run(
        commits: [String],
        noCommit: Bool = false,
        appendSourceToMessage: Bool = true,
        mainline: Int? = nil,
        in repo: URL
    ) async throws {
        _ = try await Git.run(
            args(commits: commits, noCommit: noCommit, appendSourceToMessage: appendSourceToMessage, mainline: mainline),
            in: repo
        )
    }

    public static func isInProgress(in repo: URL) -> Bool {
        InProgressCommand.hasStateFile("CHERRY_PICK_HEAD", in: repo)
    }
}

/// Revert command, mirrors src/Commands/Revert.cs and src/ViewModels/Revert.cs.
public enum RevertCommand {
    public static func args(
        commit: String,
        autoCommit: Bool = true,
        mainline: Int? = nil
    ) -> [String] {
        var result = ["revert"]
        if let mainline, mainline >= 1 {
            result.append("-m")
            result.append("\(mainline)")
        }
        result.append(commit)
        result.append("--no-edit")
        if !autoCommit {
            result.append("--no-commit")
        }
        return result
    }

    public static func run(
        commit: String,
        autoCommit: Bool = true,
        mainline: Int? = nil,
        in repo: URL
    ) async throws {
        _ = try await Git.run(
            args(commit: commit, autoCommit: autoCommit, mainline: mainline),
            in: repo
        )
    }

    public static func isInProgress(in repo: URL) -> Bool {
        InProgressCommand.hasStateFile("REVERT_HEAD", in: repo)
    }
}
