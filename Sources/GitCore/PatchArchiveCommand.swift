import Foundation

public enum ApplyWhitespaceMode: String, CaseIterable, Identifiable, Sendable {
    case nowarn
    case warn
    case fix
    case error
    case errorAll = "error-all"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nowarn: "No Warning (nowarn)"
        case .warn: "Warn (warn)"
        case .fix: "Fix (fix)"
        case .error: "Error on First (error)"
        case .errorAll: "Error on All (error-all)"
        }
    }
}

/// Patch & archive git commands, mirroring C# `Commands/Apply.cs`, `FormatPatch.cs`, `SaveChangesAsPatch.cs`, `Archive.cs`.
public enum PatchArchiveCommand {
    public static func applyArgs(
        file: URL,
        ignoreWhitespace: Bool = false,
        whitespaceMode: ApplyWhitespaceMode = .nowarn
    ) -> [String] {
        var args = ["apply"]
        if ignoreWhitespace {
            args.append("--ignore-whitespace")
        } else {
            args.append("--whitespace=\(whitespaceMode.rawValue)")
        }
        args.append(file.path)
        return args
    }

    public static func applyPatch(
        file: URL,
        ignoreWhitespace: Bool = false,
        whitespaceMode: ApplyWhitespaceMode = .nowarn,
        in repo: URL
    ) async throws {
        _ = try await Git.run(
            applyArgs(file: file, ignoreWhitespace: ignoreWhitespace, whitespaceMode: whitespaceMode),
            in: repo
        )
    }

    public static func formatPatchArgs(commit: String, saveTo: URL) -> [String] {
        ["format-patch", commit, "-1", "--output=\(saveTo.path)"]
    }

    public static func formatPatch(commit: String, saveTo: URL, in repo: URL) async throws {
        _ = try await Git.run(formatPatchArgs(commit: commit, saveTo: saveTo), in: repo)
    }

    public static func saveLocalChangeDiffArgs(path: String, isStaged: Bool, isUntracked: Bool, amendParent: String? = nil) -> [String] {
        var args = ["diff", "--no-color", "--no-ext-diff", "--ignore-cr-at-eol", "--unified=4"]
        if isStaged {
            args.append("--cached")
            if let amendParent { args.append(amendParent) }
            args.append("--")
            args.append(path)
        } else if isUntracked {
            args.append(contentsOf: ["--no-index", "/dev/null", path])
        } else {
            args.append("--")
            args.append(path)
        }
        return args
    }

    public static func saveLocalChangesAsPatch(
        _ changes: [LocalChange],
        isStaged: Bool,
        saveTo: URL,
        in repo: URL
    ) async throws {
        var combined = Data()
        for change in changes {
            let isUntracked = !isStaged && change.workTree == .untracked
            let args = saveLocalChangeDiffArgs(
                path: change.path, isStaged: isStaged, isUntracked: isUntracked, amendParent: change.amendParent
            )
            let result = try await Git.runCapture([Staging.literal] + args, in: repo)
            // `git diff --no-index` returns exit code 1 when files differ, which is expected.
            if result.exitCode != 0 && !(isUntracked && result.exitCode == 1) {
                let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw GitError(message: msg.isEmpty ? "git diff exited with \(result.exitCode)" : msg)
            }
            combined.append(result.stdoutData)
            if !combined.isEmpty && combined.last != 0x0A {
                combined.append(0x0A)
            }
        }
        try combined.write(to: saveTo, options: .atomic)
    }

    /// Files' changes between two revisions (`end` empty means the working tree), C# `SaveChangesAsPatch`.
    /// A renamed file passes both paths, so the patch keeps the rename.
    public static func revisionDiffArgs(paths: [String], start: String, end: String) -> [String] {
        var args = ["diff", "--no-color", "--no-ext-diff", "--binary", "-M", start]
        if !end.isEmpty { args.append(end) }
        return args + ["--"] + paths
    }

    public static func saveRevisionDiffAsPatch(
        paths: [String], start: String, end: String, saveTo: URL, in repo: URL
    ) async throws {
        let result = try await Git.runCapture([Staging.literal] + revisionDiffArgs(paths: paths, start: start, end: end), in: repo)
        guard result.exitCode == 0 else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(message: msg.isEmpty ? "git diff exited with \(result.exitCode)" : msg)
        }
        try result.stdoutData.write(to: saveTo, options: .atomic)
    }

    public static func archiveArgs(revision: String, saveTo: URL) -> [String] {
        ["archive", "--format=zip", "--verbose", "--output=\(saveTo.path)", revision]
    }

    public static func archive(revision: String, saveTo: URL, in repo: URL) async throws {
        _ = try await Git.run(archiveArgs(revision: revision, saveTo: saveTo), in: repo)
    }
}
