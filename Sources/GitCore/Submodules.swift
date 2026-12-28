import Foundation

/// A submodule from `git submodule status` plus `.gitmodules` (C# `Models/Submodule.cs`).
public struct Submodule: Identifiable, Hashable, Sendable {
    public enum Status: Sendable { case normal, notInitialized, revisionChanged, unmerged, modified }

    public var path: String
    public var sha: String
    public var url = ""
    public var branch = ""
    public var status: Status

    public var id: String { path }
    public var isInitialized: Bool { status != .notInitialized }

    public init(path: String, sha: String, status: Status) {
        self.path = path
        self.sha = sha
        self.status = status
    }
}

/// Git commands and parsers for submodules (C# `Commands/QuerySubmodules.cs`, `Commands/Submodule.cs`).
public enum Submodules {
    public static let statusArgs = ["submodule", "status"]
    public static let modulesArgs = ["config", "--file", ".gitmodules", "--list"]

    /// Parses lines like `-<sha> path`, `+<sha> path (desc)`, `U<sha> path`, ` <sha> path (desc)`.
    public static func parseStatus(_ output: String) -> [Submodule] {
        let regex = /^([U\-\+ ])([0-9a-f]+)\s(.*?)(\s\(.*\))?$/
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let m = String(line).wholeMatch(of: regex) else { return nil }
            let status: Submodule.Status = switch m.1 {
            case "-": .notInitialized
            case "+": .revisionChanged
            case "U": .unmerged
            default: .normal
            }
            return Submodule(path: String(m.3), sha: String(m.2), status: status)
        }
    }

    /// Fills url and branch from `git config --file .gitmodules --list`, matched by `submodule.<name>.path`.
    public static func applyModules(_ output: String, to modules: inout [Submodule]) {
        var info: [String: [String: String]] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let m = String(line).wholeMatch(of: /^submodule\.(\S*)\.(\w+)=(.*)$/) else { continue }
            info[String(m.1), default: [:]][String(m.2)] = String(m.3)
        }
        for values in info.values {
            guard let path = values["path"], let i = modules.firstIndex(where: { $0.path == path }) else { continue }
            modules[i].url = values["url"] ?? ""
            modules[i].branch = values["branch"] ?? ""
        }
    }

    /// Marks submodules listed in the parent's `status --porcelain` as modified (dirty work tree or new commits).
    public static func applyDirty(_ porcelain: String, to modules: inout [Submodule]) {
        for line in porcelain.split(whereSeparator: \.isNewline) {
            guard let m = String(line).wholeMatch(of: /^\s?[\w\?]{1,4}\s+(.+)$/),
                  let i = modules.firstIndex(where: { $0.path == String(m.1) && $0.status == .normal }) else { continue }
            modules[i].status = .modified
        }
    }

    public static func load(in repo: URL) async -> [Submodule] {
        guard FileManager.default.fileExists(atPath: repo.appendingPathComponent(".gitmodules").path),
              let out = try? await Git.run(statusArgs, in: repo) else { return [] }
        var modules = parseStatus(out)
        guard !modules.isEmpty else { return [] }
        if let list = try? await Git.run(modulesArgs, in: repo) { applyModules(list, to: &modules) }
        let normal = modules.filter { $0.status == .normal }.map(\.path)
        if !normal.isEmpty, let status = try? await Git.run(["--no-optional-locks", "status", "--porcelain", "--"] + normal, in: repo) {
            applyDirty(status, to: &modules)
        }
        return modules
    }

    public static func addArgs(url: String, path: String) -> [String] {
        ["-c", "protocol.file.allow=always", "submodule", "add", url, path]
    }

    public static func updateArgs(paths: [String], initialize: Bool = true, recursive: Bool = true, remote: Bool = false) -> [String] {
        var args = ["submodule", "update"]
        if initialize { args.append("--init") }
        if recursive { args.append("--recursive") }
        if remote { args.append("--remote") }
        return paths.isEmpty ? args : args + ["--"] + paths
    }

    /// C# `ChangeSubmoduleUrl`, `SetSubmoduleBranch`: an empty branch goes back to the remote's default.
    public static func setURLArgs(path: String, url: String) -> [String] { ["submodule", "set-url", "--", path, url] }
    public static func setBranchArgs(path: String, branch: String) -> [String] {
        branch.isEmpty ? ["submodule", "set-branch", "-d", "--", path] : ["submodule", "set-branch", "-b", branch, "--", path]
    }
    public static func deinitArgs(path: String) -> [String] { ["submodule", "deinit", "-f", "--", path] }
    public static func removeArgs(path: String) -> [String] { ["rm", "-rf", path] }

    public static func add(url: String, path: String, in repo: URL) async throws {
        try await RemoteCommand.signedIn(to: nil, submodules: RemoteCommand.submoduleAddresses(adding: url, in: repo), in: repo) { env in
            _ = try await Git.run(addArgs(url: url, path: path), in: repo, extraEnv: env)
            _ = try await Git.run(updateArgs(paths: [path]), in: repo, extraEnv: env)
        }
    }

    public static func update(paths: [String], remote: Bool = false, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: nil, submodules: RemoteCommand.submoduleAddresses(in: repo), in: repo) { env in
            try await Git.run(updateArgs(paths: paths, remote: remote), in: repo, extraEnv: env)
        }
    }

    /// Initialized submodules checked out at another commit than the one the repository asks for.
    public static func outOfStep(in repo: URL) async throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: repo.appendingPathComponent(".gitmodules").path) else { return [] }
        return Set(parseStatus(try await Git.run(statusArgs, in: repo)).filter { $0.status == .revisionChanged }.map(\.path))
    }

    /// Moves submodules to the commit a checkout or pull asks for (C# `Repository.AutoUpdateSubmodulesAsync`).
    /// `before` is `outOfStep` from before it: those the user moved, so they stay. Nothing new is initialized.
    public static func followParent(before: Set<String>, in repo: URL) async throws {
        let paths = try await outOfStep(in: repo).subtracting(before).sorted()
        guard !paths.isEmpty else { return }
        _ = try await RemoteCommand.signedIn(to: nil, submodules: RemoteCommand.submoduleAddresses(in: repo), in: repo) { env in
            try await Git.run(updateArgs(paths: paths, initialize: false), in: repo, extraEnv: env)
        }
    }

    /// Same two steps as C# `DeleteSubmodule`: deinit, then `git rm`.
    public static func remove(path: String, in repo: URL) async throws {
        _ = try await Git.run(deinitArgs(path: path), in: repo)
        _ = try await Git.run(removeArgs(path: path), in: repo)
    }
}
