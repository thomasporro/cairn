import Foundation

/// A stash whose changes were put back with conflicts, saved so Cairn still knows it once the
/// conflicts are resolved and git no longer can tell.
public struct StashConflictRecord: Codable, Equatable, Sendable {
    public let stashSHA: String
    /// HEAD when the conflict was found: once it moves, the user has gone on and the record is stale.
    public let headSHA: String

    public init(stashSHA: String, headSHA: String) {
        self.stashSHA = stashSHA
        self.headSHA = headSHA
    }
}

extension StashConflictRecord {
    /// The record to keep after a reload. `found` is what `StashConflict.find` saw, nil for nothing.
    public static func next(current: Self?, found: Stash?, head: String?, stashes: [Stash]) -> Self? {
        guard let head else { return nil }
        if let found { return Self(stashSHA: found.sha, headSHA: head) }
        guard let current, current.headSHA == head, stashes.contains(where: { $0.sha == current.stashSHA }) else { return nil }
        return current
    }
}

/// Conflicts left by `git stash pop` or `apply`. Git marks them with nothing like `MERGE_HEAD`,
/// so the stash is found from the files: in such a conflict "theirs" (stage 3) is the stash's copy.
public enum StashConflict {
    /// Enough files to tell stashes apart, few enough to stay one quick `cat-file`.
    static let sampleSize = 20

    /// The newest stash that holds every sampled conflicted file exactly as git is putting it back.
    /// Nil while a merge, rebase, cherry-pick, revert or am is in progress, or when no stash matches.
    public static func find(among stashes: [Stash], in repo: URL) async throws -> Stash? {
        guard !stashes.isEmpty, InProgressCommand.detect(in: repo) == nil else { return nil }
        let theirs = theirBlobs(try await Git.run(["ls-files", "-u", "-z"], in: repo))
        // cat-file reads one object per line.
        let sample = theirs.filter { !$0.path.contains("\n") }.prefix(sampleSize)
        guard !sample.isEmpty else { return nil }

        let lines = stashes.flatMap { stash in sample.map { "\(stash.sha):\($0.path)" } }
        let output = try await Git.run(["cat-file", "--batch-check=%(objectname)"], in: repo,
                                       input: lines.joined(separator: "\n") + "\n")
        let found = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard found.count >= lines.count else { return nil }
        for (i, stash) in stashes.enumerated() {
            let blobs = found[(i * sample.count)..<((i + 1) * sample.count)]
            if zip(blobs, sample).allSatisfy({ $0 == $1.blob }) { return stash }
        }
        return nil
    }

    /// Path and stage-3 blob of each conflicted file in `git ls-files -u -z` output.
    static func theirBlobs(_ lsFilesOutput: String) -> [(path: String, blob: String)] {
        lsFilesOutput.split(separator: "\0").compactMap { entry in
            // "<mode> <blob> <stage>\t<path>"
            guard let tab = entry.firstIndex(of: "\t") else { return nil }
            let fields = entry[..<tab].split(separator: " ")
            guard fields.count == 3, fields[2] == "3" else { return nil }
            return (String(entry[entry.index(after: tab)...]), String(fields[1]))
        }
    }

    /// Files the stash changes, in its index or its working tree. Its untracked files are not included.
    static func paths(of stash: Stash, in repo: URL) async throws -> [String] {
        guard let base = stash.parents.first else { return [] }
        var paths: [String] = []
        for side in [stash.sha] + stash.parents.dropFirst().prefix(1) {
            let out = try await Git.run(["diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", base, side], in: repo)
            paths += out.split(separator: "\0").map(String.init)
        }
        return Array(Set(paths)).sorted()
    }

    /// Puts the stash's files back as HEAD has them and keeps the stash, so its changes can be
    /// reapplied later. Other files are left alone: git refused to apply the stash over local
    /// changes to them, so they hold nothing else.
    public static func cancelReapply(_ stash: Stash, in repo: URL) async throws {
        let changed = Set(try await paths(of: stash, in: repo))
        guard !changed.isEmpty else { return }
        // `restore` fails on a path neither HEAD nor the index has, such as one only the stash deletes.
        let inHead = try await Git.run(["ls-tree", "-r", "-z", "--name-only", "--full-tree", "HEAD"], in: repo)
        let inIndex = try await Git.run(["ls-files", "-z"], in: repo)
        let known = Set((inHead + inIndex).split(separator: "\0").map(String.init))
        let paths = changed.filter(known.contains).sorted()
        guard !paths.isEmpty else { return }
        try await Staging.withPathspecFile(paths: paths) { file in
            _ = try await Git.run(
                [Staging.literal, "restore", "--source=HEAD", "--staged", "--worktree"] + Staging.pathspecFlags(file),
                in: repo
            )
        }
    }
}
