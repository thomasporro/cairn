import Foundation

/// Changed files between two revisions, or a revision and the working tree
/// (C# `Commands/CompareRevisions.cs`). An empty revision means the working tree.
public enum CompareRevisions {
    /// `start end`; working-tree start becomes `-R end`, working-tree end is just `start`.
    public static func revisionArgs(start: String, end: String) -> [String] {
        if start.isEmpty { return ["-R", end] }
        if end.isEmpty { return [start] }
        return [start, end]
    }

    public static func args(start: String, end: String) -> [String] {
        ["diff", "--name-status", "-M", "-z"] + revisionArgs(start: start, end: end)
    }

    public static func load(start: String, end: String, in repo: URL) async throws -> [FileChange] {
        Diff.parse(try await Git.run(args(start: start, end: end), in: repo))
    }
}
