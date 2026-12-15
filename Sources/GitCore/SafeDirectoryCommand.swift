import Foundation

/// Detects Git's `dubious ownership` (`safe.directory`) error and adds a directory to global
/// `safe.directory` config (C# `Models/SafeDirectories.cs` + `Commands/AddSafeDirectory.cs`).
public enum SafeDirectoryCommand {
    public static func isDubiousOwnership(_ output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.localizedCaseInsensitiveContains("detected dubious ownership")
            || trimmed.localizedCaseInsensitiveContains("unsafe repository")
    }

    /// Returns the first line of git's stderr (e.g. `"fatal: detected dubious ownership in repository at '...'"`),
    /// stripping owner SIDs and the suggested command hint (C# `TrustRepository.GetReason`).
    public static func firstErrorLine(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let newline = trimmed.firstIndex(where: \.isNewline) {
            return trimmed[..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Returns the path to add to `safe.directory`, preferring git's own suggested value from `output`
    /// and falling back to a normalized form of `path`.
    public static func suggestedDirectory(for path: String, from output: String) -> String {
        if let suggested = parseSuggestedValue(output), !suggested.isEmpty {
            return suggested
        }
        return normalize(path)
    }

    public static func addArgs(directory: String) -> [String] {
        ["config", "--global", "--add", "safe.directory", directory]
    }

    /// Runs `git config --global --add safe.directory <directory>`.
    /// Pass `globalFile` (`GIT_CONFIG_GLOBAL`) in tests and snapshot mode to avoid touching `~/.gitconfig`.
    public static func add(directory: String, globalFile: URL? = nil) async throws {
        let extraEnv = globalFile.map { ["GIT_CONFIG_GLOBAL": $0.path] } ?? [:]
        let out = try await Git.runCapture(
            addArgs(directory: directory),
            in: FileManager.default.homeDirectoryForCurrentUser,
            extraEnv: extraEnv
        )
        guard out.exitCode == 0 else {
            let msg = out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(message: msg.isEmpty ? "git exited with \(out.exitCode)" : msg)
        }
    }

    private static func normalize(_ path: String) -> String {
        let slashed = path.replacingOccurrences(of: "\\", with: "/")
        var result = slashed
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func parseSuggestedValue(_ output: String) -> String? {
        guard !output.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"--add\s+safe\.directory\s+([^\r\n]+)"#) else {
            return nil
        }
        let range = NSRange(output.startIndex..., in: output)
        guard let match = regex.firstMatch(in: output, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: output) else {
            return nil
        }
        let raw = output[valueRange].trimmingCharacters(in: .whitespacesAndNewlines)
        return dequote(raw)
    }

    /// Decodes git's `sq_quote_buf()` output (`'...'` with `'\''` and `'\!'`), or `"..."`.
    static func dequote(_ value: String) -> String {
        let chars = Array(value)
        if chars.count > 1 && chars.first == "'" {
            var out = ""
            out.reserveCapacity(chars.count)
            var i = 1
            while i < chars.count {
                let c = chars[i]
                if c != "'" {
                    out.append(c)
                    i += 1
                    continue
                }
                if i == chars.count - 1 {
                    return out
                }
                if i + 3 < chars.count && chars[i + 1] == "\\" && (chars[i + 2] == "'" || chars[i + 2] == "!") && chars[i + 3] == "'" {
                    out.append(chars[i + 2])
                    i += 4
                    continue
                }
                return ""
            }
            return ""
        }
        if chars.count > 1 && chars.first == "\"" && chars.last == "\"" {
            return String(chars[1..<(chars.count - 1)])
        }
        return value
    }
}
