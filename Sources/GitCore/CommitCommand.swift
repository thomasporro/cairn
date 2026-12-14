import Foundation

/// Commit and commit-message query commands, mirrors src/Commands/Commit.cs and QueryCommitFullMessage.cs.
public enum CommitCommand {
    public static let subjectGuideLength = 72

    public static func args(
        messageFile: String,
        amend: Bool = false,
        signOff: Bool = false,
        noVerify: Bool = false,
        resetAuthor: Bool = false
    ) -> [String] {
        var result = ["commit", "--allow-empty", "--file=\(messageFile)"]
        if signOff {
            result.append("--signoff")
        }
        if noVerify {
            result.append("--no-verify")
        }
        if amend {
            result.append("--amend")
            if resetAuthor {
                result.append("--reset-author")
            }
            result.append("--no-edit")
        }
        return result
    }

    public static func fullMessageArgs(ref: String = "HEAD") -> [String] {
        ["show", "--no-show-signature", "--format=%B", "-s", ref]
    }

    public static func commit(
        message: String,
        amend: Bool = false,
        signOff: Bool = false,
        noVerify: Bool = false,
        resetAuthor: Bool = false,
        in repo: URL
    ) async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sourcegit-commit-msg-\(UUID().uuidString).txt")
        try Data(message.utf8).write(to: tmp, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmp) }

        _ = try await Git.run(
            args(
                messageFile: tmp.path,
                amend: amend,
                signOff: signOff,
                noVerify: noVerify,
                resetAuthor: resetAuthor
            ),
            in: repo
        )
    }

    public static func loadFullMessage(ref: String = "HEAD", in repo: URL) async throws -> String {
        var out = try await Git.run(fullMessageArgs(ref: ref), in: repo)
        while let last = out.last, last.isNewline {
            out.removeLast()
        }
        return out
    }

    public static func subjectLength(of message: String) -> Int {
        guard let firstLine = message.split(separator: "\n", omittingEmptySubsequences: false).first else {
            return 0
        }
        return firstLine.count
    }
}
