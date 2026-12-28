import Foundation

public struct LFSLock: Identifiable, Hashable, Codable, Sendable {
    public struct Owner: Hashable, Codable, Sendable {
        public let name: String

        public init(name: String) {
            self.name = name
        }
    }

    public let id: String
    public let path: String
    public let owner: Owner?

    public var ownerName: String { owner?.name ?? "" }

    public init(id: String, path: String, owner: Owner? = nil) {
        self.id = id
        self.path = path
        self.owner = owner
    }
}

/// Git LFS commands and detection, mirroring C# `Commands/LFS.cs` and `Repository.IsLFSEnabled()`.
public enum LFSCommand {
    public static func isEnabled(in repo: URL) -> Bool {
        let hookURL = InProgressCommand.resolveCommonDir(in: repo).appendingPathComponent("hooks/pre-push")
        if let content = try? String(contentsOf: hookURL, encoding: .utf8),
           content.contains("git lfs pre-push")
        {
            return true
        }
        let attrsURL = repo.appendingPathComponent(".gitattributes")
        if let content = try? String(contentsOf: attrsURL, encoding: .utf8),
           content.contains("filter=lfs")
        {
            return true
        }
        return false
    }

    public static let installArgs: [String] = ["lfs", "install", "--local"]

    public static func trackArgs(pattern: String, isFilenameMode: Bool) -> [String] {
        var args = ["lfs", "track"]
        if isFilenameMode {
            args.append("--filename")
        }
        args.append(pattern)
        return args
    }

    public static func fetchArgs(remote: String) -> [String] {
        ["lfs", "fetch", remote]
    }

    public static func pullArgs(remote: String) -> [String] {
        ["lfs", "pull", remote]
    }

    public static func pushArgs(remote: String) -> [String] {
        ["lfs", "push", remote]
    }

    public static let pruneArgs: [String] = ["lfs", "prune"]

    public static func locksArgs(remote: String) -> [String] {
        ["lfs", "locks", "--json", "--remote=\(remote)"]
    }

    public static func lockArgs(remote: String, path: String) -> [String] {
        ["lfs", "lock", "--remote=\(remote)", path]
    }

    public static func unlockArgs(remote: String, path: String, force: Bool) -> [String] {
        var args = ["lfs", "unlock", "--remote=\(remote)"]
        if force {
            args.append("-f")
        }
        args.append(path)
        return args
    }

    public static func parseLocks(_ json: String) -> [LFSLock] {
        guard let data = json.data(using: .utf8),
              let locks = try? JSONDecoder().decode([LFSLock].self, from: data)
        else {
            return []
        }
        return locks
    }

    public static func install(in repo: URL) async throws {
        _ = try await Git.run(installArgs, in: repo)
    }

    public static func track(pattern: String, isFilenameMode: Bool, in repo: URL) async throws {
        _ = try await Git.run(trackArgs(pattern: pattern, isFilenameMode: isFilenameMode), in: repo)
    }

    public static func fetch(remote: String, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, in: repo) { try await Git.run(fetchArgs(remote: remote), in: repo, extraEnv: $0) }
    }

    public static func pull(remote: String, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, in: repo) { try await Git.run(pullArgs(remote: remote), in: repo, extraEnv: $0) }
    }

    public static func push(remote: String, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { try await Git.run(pushArgs(remote: remote), in: repo, extraEnv: $0) }
    }

    public static func prune(in repo: URL) async throws {
        _ = try await Git.run(pruneArgs, in: repo)
    }

    public static func locks(remote: String, in repo: URL) async throws -> [LFSLock] {
        let out = try await RemoteCommand.signedIn(to: remote, in: repo) { try await Git.run(locksArgs(remote: remote), in: repo, extraEnv: $0) }
        return parseLocks(out)
    }

    public static func lock(remote: String, path: String, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { try await Git.run(lockArgs(remote: remote, path: path), in: repo, extraEnv: $0) }
    }

    public static func unlock(remote: String, path: String, force: Bool, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { try await Git.run(unlockArgs(remote: remote, path: path, force: force), in: repo, extraEnv: $0) }
    }
}
