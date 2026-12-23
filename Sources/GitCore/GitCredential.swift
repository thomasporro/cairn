import Foundation

/// A username/password (or PAT/token) retrieved non-interactively from `git credential fill`.
public struct GitCredentialValue: Equatable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    /// HTTP `Basic` Authorization header value (`Basic base64(username:password)`).
    public var basicAuthHeader: String {
        let raw = "\(username):\(password)"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }
}

/// Non-interactive reader for Git's configured credential helper (macOS Keychain, Git Credential Manager, etc.).
public enum GitCredential: Sendable {
    /// Parses `key=value` output lines from `git credential fill`.
    public static func parseOutput(_ output: String) -> GitCredentialValue? {
        var username = ""
        var password = ""
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq])
            let value = String(line[line.index(after: eq)...])
            switch key {
            case "username": username = value
            case "password": password = value
            default: break
            }
        }
        guard !password.isEmpty else { return nil }
        return GitCredentialValue(username: username, password: password)
    }

    /// Formats the stdin payload for `git credential fill`.
    public static func requestInput(for url: URL) -> String {
        var lines: [String] = []
        let scheme = url.scheme ?? "https"
        lines.append("protocol=\(scheme)")
        if let host = url.host, !host.isEmpty {
            if let port = url.port {
                lines.append("host=\(host):\(port)")
            } else {
                lines.append("host=\(host)")
            }
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty {
            lines.append("path=\(path)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }

    /// Reads a cached credential for `url` from `git credential fill` without ever prompting the user.
    /// Returns `nil` if no credential is stored or if the helper times out.
    public static func fill(for url: URL, in directory: URL? = nil, timeoutSeconds: Double = 3.0) async -> GitCredentialValue? {
        let input = requestInput(for: url)
        return await withCheckedContinuation { continuation in
            Git.readOnOwnThread {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = ["git", "credential", "fill"]
                if let directory {
                    process.currentDirectoryURL = directory
                }
                var env = ProcessInfo.processInfo.environment
                env["GIT_TERMINAL_PROMPT"] = "0"
                env["GCM_INTERACTIVE"] = "never"
                env["GIT_ASKPASS"] = ""
                env["SSH_ASKPASS"] = ""
                process.environment = env

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                if let data = input.data(using: .utf8) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                }
                try? stdinPipe.fileHandleForWriting.close()

                // Its own queue: the global ones can be full of waiting git runs, and the timeout would wait too.
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "GitCredential.timeout"))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()

                guard process.terminationStatus == 0,
                      let text = String(data: outData, encoding: .utf8) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: parseOutput(text))
            }
        }
    }
}
