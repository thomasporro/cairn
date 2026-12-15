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

        // Replace positional parameters $N..$1 in reverse order so $10 doesn't collide with $1.
        for idx in stride(from: parameters.count - 1, through: 0, by: -1) {
            result = result.replacingOccurrences(of: "$\(idx + 1)", with: parameters[idx])
        }

        return result
    }

    public static func splitArguments(_ commandLine: String) -> [String] {
        var args: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escapeNext = false

        for ch in commandLine {
            if escapeNext {
                current.append(ch)
                escapeNext = false
                continue
            }
            if ch == "\\", !inSingleQuote {
                escapeNext = true
                continue
            }
            if ch == "'", !inDoubleQuote {
                inSingleQuote.toggle()
                continue
            }
            if ch == "\"", !inSingleQuote {
                inDoubleQuote.toggle()
                continue
            }
            if ch.isWhitespace, !inSingleQuote, !inDoubleQuote {
                if !current.isEmpty {
                    args.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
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
        let expandedArgs = expand(action.arguments, context: context, parameters: parameters)
        let argv = splitArguments(expandedArgs)

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.currentDirectoryURL = repo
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

            try proc.run()
            if !action.waitForExit {
                return CustomActionResult(exitCode: 0, stdout: "", stderr: "")
            }

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()

            return CustomActionResult(
                exitCode: proc.terminationStatus,
                stdout: String(data: outData, encoding: .utf8) ?? "",
                stderr: String(data: errData, encoding: .utf8) ?? ""
            )
        }.value
    }
}
