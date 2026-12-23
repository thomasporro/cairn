import Foundation

public enum CustomActionScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case repository
    case commit
    case branch
    case tag
    case remote
    case file

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .repository: "Repository"
        case .commit: "Commit"
        case .branch: "Branch"
        case .tag: "Tag"
        case .remote: "Remote"
        case .file: "File"
        }
    }
}

/// User-defined shell command with C# SourceGit placeholder variables (`Models/CustomAction.cs`).
public struct CustomAction: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var scope: CustomActionScope
    public var executable: String
    public var arguments: String
    public var waitForExit: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        scope: CustomActionScope = .repository,
        executable: String,
        arguments: String = "",
        waitForExit: Bool = true
    ) {
        self.id = id
        self.name = name
        self.scope = scope
        self.executable = executable
        self.arguments = arguments
        self.waitForExit = waitForExit
    }
}

public struct CustomActionContext: Hashable, Sendable {
    public var repoPath: String
    public var currentBranch: String?
    public var targetBranch: String?
    public var targetBranchFriendlyName: String?
    public var remote: String?
    public var sha: String?
    public var tag: String?
    public var file: String?

    public init(
        repoPath: String,
        currentBranch: String? = nil,
        targetBranch: String? = nil,
        targetBranchFriendlyName: String? = nil,
        remote: String? = nil,
        sha: String? = nil,
        tag: String? = nil,
        file: String? = nil
    ) {
        self.repoPath = repoPath
        self.currentBranch = currentBranch
        self.targetBranch = targetBranch
        self.targetBranchFriendlyName = targetBranchFriendlyName
        self.remote = remote
        self.sha = sha
        self.tag = tag
        self.file = file
    }
}

public struct CustomActionResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var combinedOutput: String {
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty { return err }
        if err.isEmpty { return out }
        return out + "\n" + err
    }
}

/// Placeholder expansion and execution mirroring C# `ViewModels/ExecuteCustomAction.cs`.
public enum CustomActionRunner {
    public static func expand(
        _ template: String,
        context: CustomActionContext,
        parameters: [String] = []
    ) -> String {
        var result = template.replacingOccurrences(of: "${REPO}", with: context.repoPath)

        let branchName = context.targetBranch ?? context.currentBranch ?? "HEAD"
        let friendlyName = context.targetBranchFriendlyName ?? context.targetBranch ?? context.currentBranch ?? "HEAD"
        result = result
            .replacingOccurrences(of: "${BRANCH}", with: branchName)
            .replacingOccurrences(of: "${BRANCH_FRIENDLY_NAME}", with: friendlyName)

        if let remote = context.remote {
            result = result.replacingOccurrences(of: "${REMOTE}", with: remote)
        }
        if let sha = context.sha {
            result = result.replacingOccurrences(of: "${SHA}", with: sha)
        }
        if let tag = context.tag {
            result = result.replacingOccurrences(of: "${TAG}", with: tag)
        }
        if let file = context.file {
            result = result.replacingOccurrences(of: "${FILE}", with: file)
        }

        return expandParameters(result, parameters)
    }

    private static func expandParameters(_ template: String, _ parameters: [String]) -> String {
        var result = template
        // Replace positional parameters $N..$1 in reverse order so $10 doesn't collide with $1.
        for idx in stride(from: parameters.count - 1, through: 0, by: -1) {
            result = result.replacingOccurrences(of: "$\(idx + 1)", with: parameters[idx])
        }

        return result
    }

    public static func splitArguments(_ commandLine: String) -> [String] {
        var args: [String] = []
        var current = ""
        var hasToken = false
        var inSingleQuote = false
        var inDoubleQuote = false
        var escapeNext = false

        for ch in commandLine {
            if escapeNext {
                current.append(ch)
                hasToken = true
                escapeNext = false
                continue
            }
            if ch == "\\", !inSingleQuote {
                escapeNext = true
                continue
            }
            if ch == "'", !inDoubleQuote {
                inSingleQuote.toggle()
                hasToken = true
                continue
            }
            if ch == "\"", !inSingleQuote {
                inDoubleQuote.toggle()
                hasToken = true
                continue
            }
            if ch.isWhitespace, !inSingleQuote, !inDoubleQuote {
                if hasToken {
                    args.append(current)
                    current = ""
                    hasToken = false
                }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken {
            args.append(current)
        }
        return args
    }

    public static func run(
        _ action: CustomAction,
        context: CustomActionContext,
        parameters: [String] = [],
        in repo: URL
    ) async throws -> CustomActionResult {
        let exe = action.executable.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exe.isEmpty else {
            throw GitError(message: "Custom action executable is empty.")
        }
        // Split first: a repository path with a space must stay one argument.
        let argv = splitArguments(expandParameters(action.arguments, parameters)).map { expand($0, context: context) }

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.currentDirectoryURL = repo
            let env = ProcessInfo.processInfo.environment
            proc.environment = env.merging(["PATH": Git.searchPath(env["PATH"])]) { $1 }
            if exe.contains("/") {
                proc.executableURL = URL(fileURLWithPath: exe)
                proc.arguments = argv
            } else {
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                proc.arguments = [exe] + argv
            }

            let outPipe = Pipe()
            let errPipe = Pipe()
            if action.waitForExit {
                proc.standardOutput = outPipe
                proc.standardError = errPipe
            }
            // Not `waitUntilExit`: after the `await` below this can be another thread, where it misses the exit and never returns.
            let (exit, onExit) = AsyncStream.makeStream(of: Void.self)
            proc.terminationHandler = { _ in onExit.finish() }

            try proc.run()
            if !action.waitForExit {
                return CustomActionResult(exitCode: 0, stdout: "", stderr: "")
            }

            // Both pipes at once: a full stderr would block the command while we wait on stdout.
            async let errData = Task.detached { errPipe.fileHandleForReading.readDataToEndOfFile() }.value
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let stderr = String(decoding: await errData, as: UTF8.self)
            for await _ in exit {}

            return CustomActionResult(
                exitCode: proc.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: stderr
            )
        }.value
    }
}
