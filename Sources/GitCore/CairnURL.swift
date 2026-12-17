import Foundation

/// Parser, builder, and path resolver for `cairn://` deep links.
///
/// Supported format:
/// - `cairn://open?path=<percent-encoded-absolute-path>`
public enum CairnURL {
    public static let scheme = "cairn"

    public enum Action: Equatable, Sendable {
        case open(path: String)
    }

    /// Builds `cairn://open?path=<encoded-abs-path>` for a local filesystem path.
    public static func openURL(forPath path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: standardized)]
        return components.url
    }

    /// Parses a `cairn://` URL into a typed action.
    public static func parse(_ url: URL) -> Action? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard components.host?.lowercased() == "open" else { return nil }
        guard let rawPath = components.queryItems?.first(where: { $0.name == "path" })?.value else {
            return nil
        }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        return .open(path: standardized)
    }

    /// Resolves a CLI or URL path argument (`~`, relative paths, symlinks) to an absolute file URL.
    public static func resolveLocalPath(
        _ input: String,
        relativeTo currentDirectory: String = FileManager.default.currentDirectoryPath
    ) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: URL
        if trimmed.isEmpty || trimmed == "." {
            candidate = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        } else {
            let expanded = (trimmed as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") {
                candidate = URL(fileURLWithPath: expanded)
            } else {
                let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
                candidate = base.appendingPathComponent(expanded)
            }
        }
        let standardized = candidate.standardizedFileURL
        if FileManager.default.fileExists(atPath: standardized.path) {
            return standardized.resolvingSymlinksInPath().standardizedFileURL
        }
        return standardized
    }

    /// If `url` points to a regular file, returns its parent directory; otherwise returns `url`.
    public static func resolveFolder(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDir), !isDir.boolValue {
            return standardized.deletingLastPathComponent().standardizedFileURL
        }
        return standardized
    }

    /// Resolves `url` to its containing git work-tree root if inside a repository, or its folder otherwise.
    public static func resolveRepositoryOrFolder(at url: URL) async -> URL {
        let resolved = FileManager.default.fileExists(atPath: url.path)
            ? url.resolvingSymlinksInPath().standardizedFileURL
            : url.standardizedFileURL
        let folder = resolveFolder(for: resolved)
        if case .success(let root) = await InitCommand.repositoryRoot(of: folder) {
            return root
        }
        return folder
    }
}

/// Pure argument parser and helpers for the bundled `cairn` command line tool.
public enum CairnCLI {
    public static let defaultVersion = "dev"

    public enum Command: Equatable, Sendable {
        case open(path: String)
        case help
        case version
    }

    public struct ParseError: Error, LocalizedError, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    /// Parses `CommandLine.arguments` (including `argv[0]`).
    public static func parse(arguments: [String]) -> Result<Command, ParseError> {
        let args = Array(arguments.dropFirst())
        guard !args.isEmpty else {
            return .success(.open(path: "."))
        }

        if args.count == 1 {
            switch args[0] {
            case "-h", "--help":
                return .success(.help)
            case "-v", "--version":
                return .success(.version)
            default:
                break
            }
        }

        var positional: [String] = []
        var treatRemainingAsPositional = false
        for arg in args {
            if !treatRemainingAsPositional {
                if arg == "--" {
                    treatRemainingAsPositional = true
                    continue
                }
                if arg == "-h" || arg == "--help" {
                    return .success(.help)
                }
                if arg == "-v" || arg == "--version" {
                    return .success(.version)
                }
                if arg.hasPrefix("-") && arg != "-" {
                    return .failure(ParseError("Unknown option: \(arg)\nRun 'cairn --help' for usage."))
                }
            }
            positional.append(arg)
        }

        if positional.isEmpty {
            return .success(.open(path: "."))
        }
        if positional.count > 1 {
            return .failure(ParseError("Expected at most one path, got \(positional.count).\nRun 'cairn --help' for usage."))
        }
        return .success(.open(path: positional[0]))
    }

    public static func helpText(version: String = defaultVersion) -> String {
        """
        cairn \(version) — Open repositories in Cairn

        USAGE:
          cairn [path]

        ARGUMENTS:
          path              Repository or folder to open (defaults to current directory)

        OPTIONS:
          -h, --help        Show this help message
          -v, --version     Show version information
        """
    }

    public static func versionText(version: String = defaultVersion) -> String {
        "cairn \(version)"
    }

    /// Given the resolved path of the `cairn` executable, returns the enclosing `.app` bundle URL if bundled
    /// inside `<App>.app/Contents/SharedSupport/cairn` (or `Contents/MacOS/cairn`).
    public static func enclosingAppBundle(forExecutablePath executablePath: String) -> URL? {
        let execURL = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().standardizedFileURL
        let parentDir = execURL.deletingLastPathComponent()
        guard parentDir.lastPathComponent == "SharedSupport" || parentDir.lastPathComponent == "MacOS" else { return nil }
        let contentsDir = parentDir.deletingLastPathComponent()
        guard contentsDir.lastPathComponent == "Contents" else { return nil }
        let appDir = contentsDir.deletingLastPathComponent()
        guard appDir.pathExtension == "app" else { return nil }
        return appDir
    }
}
