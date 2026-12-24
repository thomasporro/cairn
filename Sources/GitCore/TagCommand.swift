import Foundation

public struct Tag: Identifiable, Hashable, Sendable {
    public let name: String
    public let sha: String
    public let isAnnotated: Bool
    public let creatorName: String
    public let creatorEmail: String
    public let creatorDate: Date
    public let message: String?

    public var id: String { name }
    public var ref: String { "refs/tags/\(name)" }

    public init(
        name: String,
        sha: String,
        isAnnotated: Bool = false,
        creatorName: String = "",
        creatorEmail: String = "",
        creatorDate: Date = Date(timeIntervalSince1970: 0),
        message: String? = nil
    ) {
        self.name = name
        self.sha = sha
        self.isAnnotated = isAnnotated
        self.creatorName = creatorName
        self.creatorEmail = creatorEmail
        self.creatorDate = creatorDate
        self.message = message
    }
}

/// Git tag query and mutation commands, mirroring `Commands/Tag.cs` and `Commands/QueryTags.cs`.
public enum TagCommand {
    public static func queryArgs(boundary: String) -> [String] {
        let format = "\(boundary)%(refname)%00%(objecttype)%00%(objectname)%00%(*objectname)%00%(taggername)±%(taggeremail:trim)%00%(creatordate:unix)%00%(contents:subject)%0a%0a%(contents:body)"
        return ["tag", "-l", "--format=\(format)"]
    }

    public static func parseTags(_ output: String, boundary: String) -> [Tag] {
        guard !output.isEmpty else { return [] }
        let records = output.components(separatedBy: boundary).filter { !$0.isEmpty }
        var tags: [Tag] = []

        for record in records {
            let subs = record.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard subs.count == 7 else { continue }
            let rawRef = subs[0]
            let name = rawRef.hasPrefix("refs/tags/") ? String(rawRef.dropFirst(10)) : rawRef
            let isAnnotated = subs[1] == "tag"
            let sha = subs[3].isEmpty ? subs[2] : subs[3]
            let (creatorName, creatorEmail) = splitCreator(subs[4])
            let creatorDate = Date(timeIntervalSince1970: TimeInterval(subs[5]) ?? 0)
            let trimmedMsg = subs[6].trimmingCharacters(in: .whitespacesAndNewlines)
            let message: String? = (trimmedMsg.isEmpty || trimmedMsg == name) ? nil : trimmedMsg

            tags.append(Tag(
                name: name,
                sha: sha,
                isAnnotated: isAnnotated,
                creatorName: creatorName,
                creatorEmail: creatorEmail,
                creatorDate: creatorDate,
                message: message
            ))
        }

        return tags.sorted { $0.creatorDate > $1.creatorDate }
    }

    public static func addLightweightArgs(name: String, basedOn: String) -> [String] {
        ["tag", "--no-sign", name, basedOn]
    }

    /// `sign` nil follows `tag.gpgsign`, which Repository Settings can set.
    public static func addAnnotatedArgs(name: String, basedOn: String, messageFile: String?, sign: Bool?) -> [String] {
        var args = ["tag"] + (sign.map { [$0 ? "--sign" : "--no-sign"] } ?? []) + ["-a", name, basedOn]
        if let messageFile {
            args.append(contentsOf: ["-F", messageFile])
        } else {
            args.append(contentsOf: ["-m", name])
        }
        return args
    }

    public static func deleteLocalArgs(name: String) -> [String] {
        ["tag", "--delete", name]
    }

    public static func pushArgs(remote: String, name: String) -> [String] {
        ["push", remote, "refs/tags/\(name)"]
    }

    public static func deleteRemoteArgs(remote: String, name: String) -> [String] {
        ["push", remote, "--delete", "refs/tags/\(name)"]
    }

    public static func list(in repo: URL) async throws -> [Tag] {
        let boundary = "----- BOUNDARY OF TAGS \(UUID().uuidString) -----"
        let out = try await Git.run(queryArgs(boundary: boundary), in: repo)
        return parseTags(out, boundary: boundary)
    }

    public static func create(
        name: String,
        basedOn: String,
        annotated: Bool,
        message: String,
        sign: Bool? = nil,
        in repo: URL
    ) async throws {
        if !annotated {
            _ = try await Git.run(addLightweightArgs(name: name, basedOn: basedOn), in: repo)
            return
        }

        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            _ = try await Git.run(addAnnotatedArgs(name: name, basedOn: basedOn, messageFile: nil, sign: sign), in: repo)
            return
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sg-tag-\(UUID().uuidString).txt")
        try message.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Git.run(addAnnotatedArgs(name: name, basedOn: basedOn, messageFile: tmp.path, sign: sign), in: repo)
    }

    public static func push(name: String, to remote: String, in repo: URL) async throws {
        _ = try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { env in
            try await Git.run(pushArgs(remote: remote, name: name), in: repo, extraEnv: env)
        }
    }

    public static func delete(name: String, fromRemotes remotes: [String], in repo: URL) async throws {
        try await RemoteCommand.prepareSignIn(to: remotes, push: true, in: repo)
        _ = try await Git.run(deleteLocalArgs(name: name), in: repo)
        var failure: (any Error)?
        for remote in remotes {
            do {
                _ = try await RemoteCommand.signedIn(to: remote, push: true, in: repo) { env in
                    try await Git.run(deleteRemoteArgs(remote: remote, name: name), in: repo, extraEnv: env)
                }
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }

    private static func splitCreator(_ raw: String) -> (String, String) {
        if let sep = raw.firstIndex(of: "±") {
            return (String(raw[..<sep]), String(raw[raw.index(after: sep)...]))
        }
        return (raw, "")
    }
}
