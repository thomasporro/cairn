import Foundation

/// Rebase command, mirrors src/Commands/Rebase.cs.
public enum RebaseCommand {
    public static func args(
        onto revision: String,
        autoStash: Bool = true,
        noVerify: Bool = false
    ) -> [String] {
        var result = ["-c", "core.commentChar=^", "-c", "core.commentString=±", "rebase"]
        if autoStash { result.append("--autostash") }
        if noVerify { result.append("--no-verify") }
        result.append(revision)
        return result
    }

    public static func rebase(
        onto revision: String,
        autoStash: Bool = true,
        noVerify: Bool = false,
        in repo: URL
    ) async throws {
        _ = try await Git.run(
            args(onto: revision, autoStash: autoStash, noVerify: noVerify),
            in: repo,
            extraEnv: ["GIT_EDITOR": "true"]
        )
    }
}
