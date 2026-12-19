import Foundation

/// One commit that touched a file or folder, with the file's change in that commit.
public struct FileVersion: Identifiable, Hashable, Sendable {
    public let commit: Commit
    /// The file's change in this commit. For folders, the first changed path under it.
    public var change: FileChange?
    public var id: String { commit.sha }
}

/// Commits that touched a path (C# `Commands/QueryFileHistory.cs` for files,
/// `ViewModels/DirHistories.cs` for folders, which drops `--follow`).
public enum FileHistory {
    public static func args(path: String, head: String? = nil, isDirectory: Bool = false) -> [String] {
        var args = ["log", "--no-show-signature", "--date-order", "-n", "10000", "--decorate=no",
                    "--format=@%H%x00%P%x00%aN±%aE%x00%at%x00%s"]
        if !isDirectory { args.append("--follow") }
        args.append("--name-status")
        if let head, !head.isEmpty { args.append(head) }
        return args + ["--", path]
    }

    public static func parse(_ output: String) -> [FileVersion] {
        var versions: [FileVersion] = []
        for raw in output.gitLines() {
            let line = String(raw)
            if line.hasPrefix("@") {
                let parts = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 5 else { continue }
                let user = parts[2].split(separator: "±", maxSplits: 1).map(String.init)
                versions.append(FileVersion(commit: Commit(
                    sha: String(parts[0].dropFirst()),
                    parents: parts[1].split(separator: " ").map(String.init),
                    refs: [],
                    author: user.first ?? "",
                    email: user.count > 1 ? user[1] : "",
                    date: Date(timeIntervalSince1970: TimeInterval(parts[3]) ?? 0),
                    subject: parts[4]
                )))
            } else if let last = versions.indices.last, versions[last].change == nil {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(\.cUnquoted)
                guard fields.count >= 2, let kind = fields[0].first, "MADTRC".contains(kind) else { continue }
                // Renames and copies print `R100\told\tnew`.
                versions[last].change = fields.count >= 3 && (kind == "R" || kind == "C")
                    ? FileChange(status: String(kind), path: fields[2], originalPath: fields[1])
                    : FileChange(status: String(kind), path: fields[1])
            }
        }
        return versions
    }

    /// The file's change in one version (C# `DiffOption(FileVersion)`): a rename diffs
    /// `<parent>:<old path>` with `<sha>:<path>`, so it is one diff, not a delete and an add.
    public static func diffTarget(for version: FileVersion) -> DiffTarget? {
        guard let change = version.change else { return nil }
        guard !change.originalPath.isEmpty, let parent = version.commit.parents.first else {
            return .commit(version.commit, change)
        }
        return .fileVersions(base: parent, target: version.commit.sha, file: change)
    }

    /// The file from one version to another (C# `DiffOption(FileVersion, FileVersion)`).
    public static func diffTarget(from start: FileVersion, to end: FileVersion) -> DiffTarget? {
        guard let startChange = start.change, let endChange = end.change else { return nil }
        let startSHA = start.commit.sha, endSHA = end.commit.sha
        if startChange.status == "D" {
            return .revisions(base: TextDiffCommand.emptyTree(for: endSHA), target: endSHA,
                              file: FileChange(status: "A", path: endChange.path))
        }
        if endChange.status == "D" {
            return .revisions(base: startSHA, target: TextDiffCommand.emptyTree(for: startSHA),
                              file: FileChange(status: "D", path: startChange.path))
        }
        if startChange.path != endChange.path {
            return .fileVersions(base: startSHA, target: endSHA,
                                 file: FileChange(status: "R", path: endChange.path, originalPath: startChange.path))
        }
        return .revisions(base: startSHA, target: endSHA, file: FileChange(status: "M", path: startChange.path))
    }

    public static func load(path: String, head: String? = nil, isDirectory: Bool = false,
                            in repo: URL) async throws -> [FileVersion] {
        parse(try await Git.run([Staging.literal] + args(path: path, head: head, isDirectory: isDirectory), in: repo))
    }
}
