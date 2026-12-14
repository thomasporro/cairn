import Foundation

/// `git init -q` (C# `Commands/Init.cs`) and the repository-root probe used before opening a folder
/// (C# `Commands/QueryRepositoryRootPath.cs`).
public enum InitCommand {
    public static let args = ["init", "-q"]

    public static func initialize(at folder: URL) async throws {
        _ = try await Git.run(args, in: folder)
    }

    /// The work-tree root containing `folder`, or git's error text when it is not inside a repository.
    public static func repositoryRoot(of folder: URL) async -> Result<URL, GitError> {
        do {
            let out = try await Git.runCapture(["rev-parse", "--show-toplevel"], in: folder)
            let root = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard out.exitCode == 0, !root.isEmpty else {
                let msg = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(GitError(message: msg.isEmpty ? "Not a git repository" : msg))
            }
            return .success(URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL)
        } catch {
            return .failure(GitError(message: "\(error)"))
        }
    }
}
