import Foundation

/// Stage and unstage commands, mirrors src/Commands/Add.cs, Restore.cs and WorkingCopy.cs.
public enum Staging {
    public static func stageArgs(pathspecFile: String) -> [String] {
        ["add", "--force", "--verbose", "--pathspec-from-file=\(pathspecFile)"]
    }

    public static func unstageArgs(pathspecFile: String) -> [String] {
        ["restore", "--staged", "--pathspec-from-file=\(pathspecFile)"]
    }

    public static func stage(_ changes: [LocalChange], in repo: URL) async throws {
        let paths = changes.map(\.path)
        guard !paths.isEmpty else { return }
        try await withPathspecFile(paths: paths) { pathspecFile in
            _ = try await Git.run(stageArgs(pathspecFile: pathspecFile), in: repo)
        }
    }

    public static func unstage(_ changes: [LocalChange], in repo: URL) async throws {
        var paths: [String] = []
        for change in changes {
            paths.append(change.path)
            if change.index == .renamed && !change.originalPath.isEmpty {
                paths.append(change.originalPath)
            }
        }
        guard !paths.isEmpty else { return }
        try await withPathspecFile(paths: paths) { pathspecFile in
            let output = try await Git.runCapture(unstageArgs(pathspecFile: pathspecFile), in: repo)
            if output.exitCode == 0 { return }
            if output.stderr.localizedCaseInsensitiveContains("could not resolve HEAD") {
                _ = try await Git.run(["rm", "--cached", "--pathspec-from-file=\(pathspecFile)"], in: repo)
                return
            }
            let msg = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(message: msg.isEmpty ? "git exited with \(output.exitCode)" : msg)
        }
    }

    /// Computes which file should become selected after removing `removedIDs` from `list`.
    public static func nextSelection(afterRemoving removedIDs: Set<String>, from list: [LocalChange]) -> String? {
        guard !removedIDs.isEmpty else { return nil }
        guard let firstRemovedIdx = list.firstIndex(where: { removedIDs.contains($0.id) }) else {
            return nil
        }
        // Prefer the first remaining item at or after the first removed index.
        if let after = list[firstRemovedIdx...].first(where: { !removedIDs.contains($0.id) }) {
            return after.id
        }
        // Otherwise fall back to the last remaining item before it.
        if let before = list[..<firstRemovedIdx].last(where: { !removedIDs.contains($0.id) }) {
            return before.id
        }
        return nil
    }

    static func withPathspecFile<T>(paths: [String], _ body: (String) async throws -> T) async throws -> T {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sourcegit-pathspec-\(UUID().uuidString).txt")
        let content = paths.joined(separator: "\n") + "\n"
        try Data(content.utf8).write(to: tmp, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmp) }
        return try await body(tmp.path)
    }
}
