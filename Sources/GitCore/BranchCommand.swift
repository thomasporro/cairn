import Foundation

/// Validates branch and tag names using the exact rules from C# `Models/RefName.cs`
/// (mirroring `git check-ref-format --allow-onelevel`).
public enum RefName {
    public static func isValidBranchName(_ name: String) -> Bool {
        guard name != "HEAD" else { return false }
        return isValidRefName(name)
    }

    public static func isValidTagName(_ name: String) -> Bool {
        isValidRefName(name)
    }

    private static func isValidRefName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        if name.hasPrefix("-") { return false }
        if name == "@" { return false }
        if name.hasPrefix("/") || name.hasSuffix("/") || name.contains("//") { return false }
        if name.hasSuffix(".") { return false }
        if name.contains("..") { return false }
        if name.contains("@{") { return false }

        for scalar in name.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return false
            }
            switch scalar {
            case " ", "~", "^", ":", "?", "*", "[", "\\":
                return false
            default:
                break
            }
        }

        for component in name.split(separator: "/", omittingEmptySubsequences: false) {
            if component.isEmpty || component.hasPrefix(".") || component.hasSuffix(".lock") {
                return false
            }
        }

        return true
    }
}

/// Branch lifecycle commands, mirroring `Commands/Branch.cs`.
public enum BranchCommand {
    public static func createArgs(name: String, basedOn: String, force: Bool) -> [String] {
        var args = ["branch"]
        if force { args.append("-f") }
        args.append(name)
        args.append(basedOn)
        return args
    }

    public static func renameArgs(from oldName: String, to newName: String) -> [String] {
        ["branch", "-M", oldName, newName]
    }

    public static func setUpstreamArgs(branch: String, tracking: String?) -> [String] {
        if let tracking, !tracking.isEmpty {
            return ["branch", branch, "-u", tracking]
        }
        return ["branch", branch, "--unset-upstream"]
    }

    public static func deleteLocalArgs(name: String, force: Bool) -> [String] {
        ["branch", force ? "-D" : "-d", name]
    }

    public static func deleteRemoteRefArgs(remote: String, name: String, force: Bool) -> [String] {
        ["branch", force ? "-D" : "-d", "-r", "\(remote)/\(name)"]
    }

    public static func deleteRemotePushArgs(remote: String, branchName: String) -> [String] {
        ["push", remote, "--delete", branchName]
    }

    public static func isUnmergedDeleteError(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("not fully merged")
    }

    public static func delete(
        branches: [Branch],
        force: Bool,
        deleteUpstream: Bool,
        in repo: URL
    ) async throws {
        for branch in branches {
            if branch.isLocal {
                try await deleteLocal(name: branch.name, force: force, in: repo)
                if deleteUpstream, let pair = branch.upstreamRemoteAndBranch {
                    try await deleteRemote(remote: pair.remote, branchName: pair.branch, in: repo)
                }
            } else if let pair = branch.remoteAndBranch {
                do {
                    try await deleteRemote(remote: pair.remote, branchName: pair.branch, in: repo)
                } catch {
                    _ = try await Git.run(
                        deleteRemoteRefArgs(remote: pair.remote, name: pair.branch, force: force),
                        in: repo
                    )
                }
            }
        }
    }

    public static func create(
        name: String,
        basedOn: String,
        checkout: Bool,
        allowOverwrite: Bool,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL
    ) async throws {
        if checkout {
            var needPopStash = false
            let force = localChangesAction == .discard

            if localChangesAction == .stashAndReapply {
                let status = try await Git.run(LocalChanges.args(), in: repo)
                if !LocalChanges.parse(status).isEmpty {
                    _ = try await Git.run(["stash", "push", "-m", "CREATE_BRANCH_AUTO_STASH"], in: repo)
                    needPopStash = true
                }
            }

            do {
                _ = try await Git.run(
                    CheckoutCommand.createBranchArgs(
                        branch: name,
                        basedOn: basedOn,
                        force: force,
                        allowOverwrite: allowOverwrite
                    ),
                    in: repo
                )
            } catch {
                if needPopStash {
                    _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
                }
                throw error
            }

            if needPopStash {
                _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
            }
        } else {
            _ = try await Git.run(createArgs(name: name, basedOn: basedOn, force: allowOverwrite), in: repo)
        }
    }

    public static func rename(from oldName: String, to newName: String, in repo: URL) async throws {
        _ = try await Git.run(renameArgs(from: oldName, to: newName), in: repo)
    }

    public static func deleteLocal(name: String, force: Bool, in repo: URL) async throws {
        _ = try await Git.run(deleteLocalArgs(name: name, force: force), in: repo)
    }

    public static func deleteRemote(remote: String, branchName: String, in repo: URL) async throws {
        _ = try await Git.run(deleteRemotePushArgs(remote: remote, branchName: branchName), in: repo)
    }

    public static func setUpstream(branch: String, tracking: String?, in repo: URL) async throws {
        _ = try await Git.run(setUpstreamArgs(branch: branch, tracking: tracking), in: repo)
    }
}
