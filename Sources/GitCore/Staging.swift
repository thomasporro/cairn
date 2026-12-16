import Foundation

/// Stage and unstage commands, mirrors src/Commands/Add.cs, Restore.cs and WorkingCopy.cs.
public enum Staging {
    /// Paths picked in the app are exact names: without this git reads `[id].txt` as a glob and
    /// also touches `i.txt`.
    static let literal = "--literal-pathspecs"

    static func pathspecFlags(_ file: String) -> [String] {
        ["--pathspec-from-file=\(file)", "--pathspec-file-nul"]
    }

    public static func stageArgs(pathspecFile: String) -> [String] {
        [literal, "add", "--force", "--verbose"] + pathspecFlags(pathspecFile)
    }

    /// `source` is the commit the index goes back to; nil is HEAD.
    public static func unstageArgs(pathspecFile: String, source: String? = nil) -> [String] {
        [literal, "restore", "--staged"] + (source.map { ["--source=\($0)"] } ?? []) + pathspecFlags(pathspecFile)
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
        // While amending, every staged file carries the same parent.
        let source = changes.first?.amendParent
        try await withPathspecFile(paths: paths) { pathspecFile in
            let output = try await Git.runCapture(unstageArgs(pathspecFile: pathspecFile, source: source), in: repo)
            if output.exitCode == 0 { return }
            if output.stderr.localizedCaseInsensitiveContains("could not resolve HEAD") {
                _ = try await Git.run([literal, "rm", "--cached", "--force"] + pathspecFlags(pathspecFile), in: repo)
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
            .appendingPathComponent("cairn-pathspec-\(UUID().uuidString).txt")
        try Data(paths.joined(separator: "\0").utf8).write(to: tmp, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmp) }
        return try await body(tmp.path)
    }
}

/// Encodes/decodes drag-and-drop payloads between the Unstaged and Staged lists.
public struct StagingDragPayload: Equatable, Sendable {
    public let fromStaged: Bool
    public let ids: [String]

    private static let unstagedPrefix = "cairn-unstaged\n"
    private static let stagedPrefix = "cairn-staged\n"

    public init(fromStaged: Bool, ids: [String]) {
        self.fromStaged = fromStaged
        self.ids = ids
    }

    public func encode() -> String {
        (fromStaged ? Self.stagedPrefix : Self.unstagedPrefix) + ids.joined(separator: "\n")
    }

    public static func decode(_ raw: String) -> StagingDragPayload? {
        if raw.hasPrefix(stagedPrefix) {
            let ids = raw.dropFirst(stagedPrefix.count).split(separator: "\n").map(String.init)
            return ids.isEmpty ? nil : StagingDragPayload(fromStaged: true, ids: ids)
        }
        if raw.hasPrefix(unstagedPrefix) {
            let ids = raw.dropFirst(unstagedPrefix.count).split(separator: "\n").map(String.init)
            return ids.isEmpty ? nil : StagingDragPayload(fromStaged: false, ids: ids)
        }
        return nil
    }
}
