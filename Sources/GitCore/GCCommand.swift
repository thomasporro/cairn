import Foundation

/// Runs `git gc --prune=now` to pack objects and prune unreachable data (C# `Commands/GC.cs`).
public enum GCCommand {
    public static let args = ["gc", "--prune=now"]

    public static func run(
        in repo: URL,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws {
        if let onOutput {
            try await Git.runStreaming(args, in: repo, onOutput: onOutput)
        } else {
            _ = try await Git.run(args, in: repo)
        }
    }
}
