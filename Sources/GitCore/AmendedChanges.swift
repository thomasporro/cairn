import Foundation

/// Everything an amended commit will contain: the index compared with the first parent of HEAD.
/// Mirrors src/Commands/QueryStagedChangesWithAmend.cs.
public enum AmendedChanges {
    public static func args(parent: String) -> [String] {
        ["diff-index", "--cached", "-M", "-z", "--name-status", parent]
    }

    public static func parse(_ output: String, parent: String) -> [LocalChange] {
        Diff.parse(output).compactMap { file in
            let state: ChangeState
            switch file.status {
            case "A": state = .added
            case "C": state = .copied
            case "D": state = .deleted
            case "M": state = .modified
            case "R": state = .renamed
            case "T": state = .typeChanged
            default: return nil // "U": a conflict, listed in Unstaged.
            }
            return LocalChange(
                index: state, workTree: .none, path: file.path, originalPath: file.originalPath, amendParent: parent
            )
        }
    }

    public static func load(in repo: URL) async throws -> [LocalChange] {
        // HEAD, then its parents.
        let shas = try await Git.run(["rev-list", "--parents", "--max-count=1", "HEAD"], in: repo)
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard let head = shas.first else { return [] }
        let parent = shas.count > 1 ? shas[1] : TextDiffCommand.emptyTree(for: head)
        return parse(try await Git.run(args(parent: parent), in: repo), parent: parent)
    }
}
