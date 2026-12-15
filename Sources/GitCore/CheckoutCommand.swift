import Foundation

/// Git checkout commands, mirroring `Commands/Checkout.cs` and `ViewModels/Checkout.cs`.
public enum CheckoutCommand {
    public static func branchArgs(branch: String, force: Bool) -> [String] {
        var args = ["checkout", "--progress"]
        if force {
            args.append("--force")
        }
        args.append(branch)
        return args
    }

    public static func createBranchArgs(
        branch: String,
        basedOn: String,
        force: Bool,
        allowOverwrite: Bool
    ) -> [String] {
        var args = ["checkout", "--progress"]
        if force {
            args.append("--force")
        }
        args.append(allowOverwrite ? "-B" : "-b")
        args.append(branch)
        args.append(basedOn)
        return args
    }

    public static func checkoutBranch(
        _ branchName: String,
        localChangesAction: DealWithLocalChanges = .doNothing,
        in repo: URL
    ) async throws {
        var needPopStash = false

        switch localChangesAction {
        case .doNothing:
            _ = try await Git.run(branchArgs(branch: branchName, force: false), in: repo)

        case .stashAndReapply:
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AUTO_STASH"], in: repo)
                needPopStash = true
            }
            do {
                _ = try await Git.run(branchArgs(branch: branchName, force: false), in: repo)
            } catch {
                if needPopStash {
                    _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
                }
                throw error
            }

        case .discard:
            _ = try await Git.run(branchArgs(branch: branchName, force: true), in: repo)
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    /// Creates a local branch from a remote branch, checks it out, and sets upstream tracking.
    public static func checkoutRemoteBranch(
        localName: String,
        remoteBranch: Branch,
        localChangesAction: DealWithLocalChanges = .doNothing,
        allowOverwrite: Bool = false,
        in repo: URL
    ) async throws {
        var needPopStash = false
        let force = localChangesAction == .discard

        if localChangesAction == .stashAndReapply {
            let status = try await Git.run(LocalChanges.args(), in: repo)
            if !LocalChanges.parse(status).isEmpty {
                _ = try await Git.run(["stash", "push", "-m", "CHECKOUT_AUTO_STASH"], in: repo)
                needPopStash = true
            }
        }

        do {
            _ = try await Git.run(
                createBranchArgs(
                    branch: localName,
                    basedOn: remoteBranch.ref,
                    force: force,
                    allowOverwrite: allowOverwrite
                ),
                in: repo
            )
            _ = try await Git.run(["branch", localName, "-u", remoteBranch.ref], in: repo)
        } catch {
            if needPopStash {
                _ = try? await Git.run(["stash", "pop", "stash@{0}"], in: repo)
            }
            throw error
        }

        if needPopStash {
            _ = try await Git.run(["stash", "pop", "stash@{0}"], in: repo)
        }
    }

    public static func detachedArgs(revision: String) -> [String] {
        ["checkout", "--detach", "--progress", revision]
    }

    public static func checkoutDetached(_ revision: String, in repo: URL) async throws {
        _ = try await Git.run(detachedArgs(revision: revision), in: repo)
    }

    public static func fileArgs(revision: String, path: String) -> [String] {
        ["checkout", revision, "--", path]
    }

    public static func checkoutFile(_ path: String, at revision: String, in repo: URL) async throws {
        _ = try await Git.run(fileArgs(revision: revision, path: path), in: repo)
    }
}
