import Foundation

public enum ResetMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case soft
    case mixed
    case hard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .soft: "Soft"
        case .mixed: "Mixed"
        case .hard: "Hard"
        }
    }

    public var flag: String {
        switch self {
        case .soft: "--soft"
        case .mixed: "--mixed"
        case .hard: "--hard"
        }
    }

    public var summary: String {
        switch self {
        case .soft: "Keep staged and working changes"
        case .mixed: "Keep working changes, unstage index"
        case .hard: "Discard all staged and working changes"
        }
    }
}

/// Reset command, mirrors src/Commands/Reset.cs.
public enum ResetCommand {
    public static func args(to revision: String, mode: ResetMode) -> [String] {
        ["reset", mode.flag, revision]
    }

    public static func reset(to revision: String, mode: ResetMode, in repo: URL) async throws {
        _ = try await Git.run(args(to: revision, mode: mode), in: repo)
    }
}
