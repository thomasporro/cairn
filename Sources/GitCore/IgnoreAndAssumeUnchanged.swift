import Foundation

/// A `.gitignore` or `.git/info/exclude` target file, mirroring C# `Models/GitIgnoreFile.cs`.
public struct GitIgnoreTarget: Identifiable, Hashable, Sendable {
    public let displayName: String
    public let fullPath: URL
    public let pattern: String
    public let isLocalOnly: Bool
    public var id: String { fullPath.path }

    public init(displayName: String, fullPath: URL, pattern: String, isLocalOnly: Bool) {
        self.displayName = displayName
        self.fullPath = fullPath
        self.pattern = pattern
        self.isLocalOnly = isLocalOnly
    }
}

/// `.gitignore` target discovery and pattern appending, mirroring C# `ViewModels/AddToIgnore.cs`.
public enum GitIgnoreHelper {
    public static func supportedTargets(repo: URL, gitDir: URL? = nil, pattern: String) -> [GitIgnoreTarget] {
        var targets: [GitIgnoreTarget] = []

        // 1. Repository root .gitignore
        targets.append(GitIgnoreTarget(
            displayName: ".gitignore",
            fullPath: repo.appendingPathComponent(".gitignore"),
            pattern: pattern,
            isLocalOnly: false
        ))

        // 2. Subfolder .gitignore if pattern lies inside a subdirectory
        var normalized = pattern.replacingOccurrences(of: "\\", with: "/")
        while normalized.hasSuffix("/") { normalized.removeLast() }
        if let lastSlash = normalized.lastIndex(of: "/"), lastSlash > normalized.startIndex {
            let parentDir = String(normalized[..<lastSlash])
            let childPattern = String(normalized[normalized.index(after: lastSlash)...])
            let suffix = pattern.hasSuffix("/") ? "/" : ""
            targets.append(GitIgnoreTarget(
                displayName: "\(parentDir)/.gitignore",
                fullPath: repo.appendingPathComponent(parentDir).appendingPathComponent(".gitignore"),
                pattern: childPattern + suffix,
                isLocalOnly: false
            ))
        }

        // 3. Local .git/info/exclude
        let resolvedGitDir = gitDir ?? repo.appendingPathComponent(".git", isDirectory: true)
        targets.append(GitIgnoreTarget(
            displayName: ".git/info/exclude",
            fullPath: resolvedGitDir.appendingPathComponent("info/exclude"),
            pattern: pattern,
            isLocalOnly: true
        ))

        return targets
    }

    public static func append(pattern: String, to fileURL: URL) throws {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try (trimmed + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
            return
        }

        let existing = try String(contentsOf: fileURL, encoding: .utf8)
        let prefix = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let updated = existing + prefix + trimmed + "\n"
        try updated.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

/// `git update-index --[no-]assume-unchanged` and `git ls-files -v`, mirroring C# `Commands/AssumeUnchanged.cs` and `QueryAssumeUnchangedFiles.cs`.
public enum AssumeUnchangedCommand {
    public static func updateArgs(path: String, assumeUnchanged: Bool) -> [String] {
        ["update-index", assumeUnchanged ? "--assume-unchanged" : "--no-assume-unchanged", "--", path]
    }

    public static let listArgs: [String] = ["ls-files", "-v"]

    public static func parseList(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw)
            guard line.hasPrefix("h ") else { return nil }
            let path = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return path.isEmpty ? nil : path
        }
    }

    public static func setAssumeUnchanged(_ path: String, enabled: Bool, in repo: URL) async throws {
        _ = try await Git.run(updateArgs(path: path, assumeUnchanged: enabled), in: repo)
    }

    public static func list(in repo: URL) async throws -> [String] {
        let out = try await Git.run(listArgs, in: repo)
        return parseList(out)
    }
}
