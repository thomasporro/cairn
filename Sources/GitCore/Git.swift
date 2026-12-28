import Foundation

public struct GitError: LocalizedError, CustomStringConvertible {
    public let message: String
    public var description: String { message }
    /// Without this `localizedDescription` reads "The operation couldn't be completed".
    public var errorDescription: String? { message }
}

private final class DataBox: @unchecked Sendable { var data = Data() }

private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var proc: Process?
    private var cancelled = false

    func set(_ p: Process) {
        lock.lock()
        proc = p
        let shouldTerminate = cancelled
        lock.unlock()
        if shouldTerminate && p.isRunning {
            p.terminate()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = proc
        lock.unlock()
        if let p, p.isRunning {
            p.terminate()
        }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var errorLines: [String] = []

    func record(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("remote: Enumerating objects:") ||
            trimmed.hasPrefix("remote: Counting objects:") ||
            trimmed.hasPrefix("remote: Compressing objects:") ||
            trimmed.hasPrefix("Filtering content:") ||
            trimmed.hasPrefix("hint:") ||
            trimmed.range(of: #"\d+%"#, options: .regularExpression) != nil {
            return
        }
        lock.lock()
        errorLines.append(trimmed)
        lock.unlock()
    }

    var message: String {
        lock.lock()
        defer { lock.unlock() }
        return errorLines.joined(separator: "\n")
    }
}

public struct GitOutput: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    /// Raw stdout bytes, for binary blobs (`git show <rev>:<path>`).
    public var stdoutData = Data()
}

private final class AskpassPathBox: @unchecked Sendable {
    private let lock = NSLock()
    private var path: String?

    func get() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return path
    }

    func set(_ newValue: String?) {
        lock.lock()
        path = newValue
        lock.unlock()
    }
}

public enum Git {
    private static let askpassBox = AskpassPathBox()

    /// Path to the app binary used as `GIT_ASKPASS` / `SSH_ASKPASS` helper.
    public static var askpassExecutablePath: String? {
        get { askpassBox.get() }
        set { askpassBox.set(newValue) }
    }

    /// Apps opened from Finder get a bare PATH without Homebrew, which hides git-lfs, git-flow
    /// and the tools hooks call (C# `Native/MacOS.cs`).
    static func searchPath(_ path: String?) -> String {
        let current = (path ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        let missing = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"].filter { !current.contains($0) }
        return (missing + current).joined(separator: ":")
    }

    /// For work the user did not start: a missing password fails instead of opening a dialog.
    /// Empty, not unset, because git would fall back to `core.askPass`.
    static let noPrompts = ["GIT_ASKPASS": "", "SSH_ASKPASS": "", "SSH_ASKPASS_REQUIRE": "never", "GCM_INTERACTIVE": "never"]

    /// Builds standard environment variables for git invocations.
    public static func environment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        askpassPath: String? = Git.askpassExecutablePath
    ) -> [String: String] {
        var env = base
        env["LANG"] = "C"
        env["LC_ALL"] = "C"
        env["GIT_TERMINAL_PROMPT"] = "0"
        // No terminal here, so an editor (a merge message in `git flow finish`) could only fail.
        env["GIT_EDITOR"] = "true"
        env["PATH"] = searchPath(base["PATH"])

        if let askpassPath, !askpassPath.isEmpty {
            env["GIT_ASKPASS"] = askpassPath
            env["SSH_ASKPASS"] = askpassPath
            env["SSH_ASKPASS_REQUIRE"] = "prefer"
            env[Askpass.envFlagKey] = Askpass.envFlagValue
            env["DISPLAY"] = "required"
        }

        return env
    }

    /// Runs `git <args>` in `repo` and returns stdout; throws with stderr on non-zero exit.
    public static func run(_ args: [String], in repo: URL, extraEnv: [String: String] = [:], input: String? = nil) async throws -> String {
        let output = try await runCapture(args, in: repo, extraEnv: extraEnv, input: input)
        if output.exitCode == 0 {
            return output.stdout
        }
        let msg = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        throw GitError(message: msg.isEmpty ? "git exited with \(output.exitCode)" : msg)
    }

    /// Runs `git <args>` in `repo` and returns stdout, stderr and exit code without throwing on non-zero exit.
    /// Terminates the child git process immediately if the calling Swift `Task` is cancelled.
    /// `input` is written to git's standard input, for commands such as `cat-file --batch-check`.
    public static func runCapture(
        _ args: [String], in repo: URL, extraEnv: [String: String] = [:], input: String? = nil
    ) async throws -> GitOutput {
        try await RecoveryStore.beforeRunning(args, in: repo)
        let identity = await CommitIdentity.options(for: args, in: repo, extraEnv: extraEnv)
        let isInternal = RecoveryStore.isInternal
        let procBox = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    if procBox.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    let start = Date()
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = ["git", "--no-pager", "-c", "core.quotepath=off"] + identity + args
                    proc.currentDirectoryURL = repo
                    proc.environment = environment().merging(extraEnv) { $1 }
                    let out = Pipe(), err = Pipe()
                    proc.standardOutput = out
                    proc.standardError = err
                    let inPipe = input.map { _ in Pipe() }
                    if let inPipe { proc.standardInput = inPipe }
                    do { try proc.run() } catch { cont.resume(throwing: error); return }
                    procBox.set(proc)

                    // Written on its own thread: git may fill stdout before it has read all of it.
                    if let inPipe, let input {
                        // Only git may hold the read end: with ours open, a write git never reads would block forever.
                        try? inPipe.fileHandleForReading.close()
                        // If git exits before reading it all, the write must fail rather than kill the app.
                        _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                        readOnOwnThread {
                            try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                            try? inPipe.fileHandleForWriting.close()
                        }
                    }

                    // Drain stderr on another thread so neither pipe can fill up and block git.
                    let errBox = DataBox()
                    let group = DispatchGroup()
                    group.enter()
                    readOnOwnThread {
                        errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    proc.waitUntilExit()

                    if procBox.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }

                    let output = GitOutput(
                        stdout: String(decoding: data, as: UTF8.self),
                        stderr: String(decoding: errBox.data, as: UTF8.self),
                        exitCode: proc.terminationStatus,
                        stdoutData: data
                    )
                    CommandLog.shared.record(args: args, directory: repo, start: start, exitCode: output.exitCode,
                                             stdout: output.stdout, stderr: output.stderr, isRecovery: isInternal)
                    cont.resume(returning: output)
                }
            }
        } onCancel: {
            procBox.cancel()
        }
    }

    /// Not on a GCD worker: each run already holds one while it waits for this, and GCD stops at 64, so enough runs at once would wait forever.
    static func readOnOwnThread(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// Runs `git <args>` streaming stdout & stderr progress lines and supporting Task cancellation.
    public static func runStreaming(
        _ args: [String],
        in repo: URL,
        extraEnv: [String: String] = [:],
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        try await RecoveryStore.beforeRunning(args, in: repo)
        let identity = await CommitIdentity.options(for: args, in: repo, extraEnv: extraEnv)
        let isInternal = RecoveryStore.isInternal
        let procBox = ProcessBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let start = Date()
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = ["git", "--no-pager", "-c", "core.quotepath=off"] + identity + args
                    proc.currentDirectoryURL = repo
                    proc.environment = environment().merging(extraEnv) { $1 }
                    let out = Pipe(), err = Pipe()
                    proc.standardOutput = out
                    proc.standardError = err

                    if procBox.isCancelled {
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    do { try proc.run() } catch { cont.resume(throwing: error); return }
                    // Registered once it runs: a cancel before that would find nothing to stop.
                    procBox.set(proc)

                    let collector = LineCollector()
                    let group = DispatchGroup()

                    func streamHandle(_ handle: FileHandle, isError: Bool) {
                        group.enter()
                        readOnOwnThread {
                            var buffer = Data()
                            while true {
                                let chunk = handle.availableData
                                if chunk.isEmpty { break }
                                buffer.append(chunk)
                                while let idx = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                                    let lineData = buffer[..<idx]
                                    buffer.removeSubrange(...idx)
                                    let line = String(decoding: lineData, as: UTF8.self)
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !line.isEmpty {
                                        onOutput(line)
                                        if isError { collector.record(line) }
                                    }
                                }
                            }
                            if !buffer.isEmpty {
                                let line = String(decoding: buffer, as: UTF8.self)
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                if !line.isEmpty {
                                    onOutput(line)
                                    if isError { collector.record(line) }
                                }
                            }
                            group.leave()
                        }
                    }

                    streamHandle(out.fileHandleForReading, isError: false)
                    streamHandle(err.fileHandleForReading, isError: true)
                    group.wait()
                    proc.waitUntilExit()
                    CommandLog.shared.record(args: args, directory: repo, start: start, exitCode: proc.terminationStatus,
                                             stdout: "", stderr: collector.message, isRecovery: isInternal)

                    if procBox.isCancelled {
                        cont.resume(throwing: CancellationError())
                    } else if proc.terminationStatus == 0 {
                        cont.resume(returning: ())
                    } else {
                        let msg = collector.message
                        cont.resume(throwing: GitError(message: msg.isEmpty ? "git exited with \(proc.terminationStatus)" : msg))
                    }
                }
            }
        } onCancel: {
            procBox.cancel()
        }
    }
}
