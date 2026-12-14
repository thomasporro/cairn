import Foundation

/// `git clone` (C# `Commands/Clone.cs`, folder naming from `ViewModels/Clone.cs`).
public enum CloneCommand {
    /// shortcut: extra args split on whitespace, no quoting; parse like a shell if users need quoted values.
    public static func args(url: String, localName: String = "", extraArgs: String = "") -> [String] {
        var result = ["clone", "--progress", "--verbose"]
        result += extraArgs.split(whereSeparator: \.isWhitespace).map(String.init)
        result.append(url)
        if !localName.isEmpty { result.append(localName) }
        return result
    }

    /// Folder git creates when no local name is given: last path part without `.git` / `.bundle`.
    public static func defaultFolderName(for url: String) -> String {
        var trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        // C# uses Path.GetFileName; also split on ':' so scp-style `host:repo.git` gives `repo`.
        var name = String(trimmed.split(whereSeparator: { $0 == "/" || $0 == ":" }).last ?? "")
        for ext in [".git", ".bundle"] where name.hasSuffix(ext) {
            name.removeLast(ext.count)
        }
        return name
    }

    /// Clones into `parent/<localName or default>` and returns that folder.
    @discardableResult
    public static func clone(
        url: String,
        into parent: URL,
        localName: String = "",
        extraArgs: String = "",
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> URL {
        try await Git.runStreaming(args(url: url, localName: localName, extraArgs: extraArgs), in: parent, onOutput: onOutput)
        let folder = localName.isEmpty ? defaultFolderName(for: url) : localName
        return parent.appendingPathComponent(folder, isDirectory: true).standardizedFileURL
    }
}
