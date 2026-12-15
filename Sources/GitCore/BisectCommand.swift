import Foundation

public struct BisectState: Equatable, Sendable {
    public let startRef: String
    public let message: String

    public init(startRef: String, message: String = "") {
        self.startRef = startRef
        self.message = message
    }
}

/// Git bisect commands and state detection, mirroring C# `Commands/Bisect.cs`.
public enum BisectCommand {
    public static func args(_ subcommand: String, revision: String? = nil) -> [String] {
        var result = ["bisect", subcommand]
        if let revision, !revision.isEmpty {
            result.append(revision)
        }
        return result
    }

    public static func detect(in repo: URL) -> BisectState? {
        let gitDir = resolveGitDir(for: repo)
        let startFile = gitDir.appendingPathComponent("BISECT_START")
        guard let raw = try? String(contentsOf: startFile, encoding: .utf8) else {
            return nil
        }
        let startRef = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return BisectState(startRef: startRef.isEmpty ? "HEAD" : startRef)
    }

    public static func start(in repo: URL) async throws -> String {
        try await runBisect("start", revision: nil, in: repo)
    }

    public static func markGood(_ revision: String? = nil, in repo: URL) async throws -> String {
        try await runBisect("good", revision: revision, in: repo)
    }

    public static func markBad(_ revision: String? = nil, in repo: URL) async throws -> String {
        try await runBisect("bad", revision: revision, in: repo)
    }

    public static func skip(_ revision: String? = nil, in repo: URL) async throws -> String {
        try await runBisect("skip", revision: revision, in: repo)
    }

    public static func reset(in repo: URL) async throws -> String {
        try await runBisect("reset", revision: nil, in: repo)
    }

    private static func runBisect(_ subcommand: String, revision: String?, in repo: URL) async throws -> String {
        let output = try await Git.runCapture(args(subcommand, revision: revision), in: repo)
        let combined = [output.stdout, output.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if output.exitCode != 0 {
            throw GitError(message: combined.isEmpty ? "git bisect \(subcommand) exited with \(output.exitCode)" : combined)
        }
        return combined
    }

    private static func resolveGitDir(for repo: URL) -> URL {
        let dotGit = repo.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir), isDir.boolValue {
            return dotGit
        }
        if let text = try? String(contentsOf: dotGit, encoding: .utf8),
           let line = text.split(whereSeparator: \.isNewline).first,
           line.hasPrefix("gitdir:")
        {
            let raw = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("/") {
                return URL(fileURLWithPath: raw, isDirectory: true)
            }
            return repo.appendingPathComponent(raw, isDirectory: true)
        }
        return dotGit
    }
}
