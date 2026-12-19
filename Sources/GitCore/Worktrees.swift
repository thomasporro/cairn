import Foundation

/// One entry of `git worktree list --porcelain` (C# `Models/Worktree.cs`).
public struct Worktree: Identifiable, Hashable, Sendable {
    public var path: String
    public var head = ""
    /// Full ref, e.g. `refs/heads/feature`; empty when detached.
    public var branch = ""
    public var isBare = false
    public var isDetached = false
    public var isLocked = false

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var branchName: String {
        branch.hasPrefix("refs/heads/") ? String(branch.dropFirst("refs/heads/".count)) : branch
    }

    public init(path: String) { self.path = path }
}

/// Git commands for worktrees (C# `Commands/Worktree.cs`).
public enum Worktrees {
    public static let listArgs = ["worktree", "list", "--porcelain"]

    public static func parse(_ output: String) -> [Worktree] {
        var worktrees: [Worktree] = []
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("worktree ") {
                worktrees.append(Worktree(path: String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            guard !worktrees.isEmpty else { continue }
            if line.hasPrefix("bare") { worktrees[worktrees.count - 1].isBare = true }
            else if line.hasPrefix("HEAD ") { worktrees[worktrees.count - 1].head = String(line.dropFirst(5)) }
            else if line.hasPrefix("branch ") { worktrees[worktrees.count - 1].branch = String(line.dropFirst(7)) }
            else if line.hasPrefix("detached") { worktrees[worktrees.count - 1].isDetached = true }
            else if line.hasPrefix("locked") { worktrees[worktrees.count - 1].isLocked = true }
        }
        return worktrees
    }

    /// `newBranch` creates a branch (`-b`); otherwise `existingBranch` is checked out (`-B` keeps C# behaviour).
    public static func addArgs(
        path: String, newBranch: String? = nil, existingBranch: String? = nil, tracking: String? = nil
    ) -> [String] {
        if let newBranch, !newBranch.isEmpty, let tracking, !tracking.isEmpty {
            return ["worktree", "add", "--track", "-b", newBranch, path, tracking]
        }
        if let newBranch, !newBranch.isEmpty { return ["worktree", "add", "-b", newBranch, path] }
        if let existingBranch, !existingBranch.isEmpty { return ["worktree", "add", "-B", existingBranch, path, existingBranch] }
        return ["worktree", "add", path]
    }

    public static func removeArgs(path: String, force: Bool) -> [String] {
        force ? ["worktree", "remove", "-f", path] : ["worktree", "remove", path]
    }

    public static func lockArgs(path: String, lock: Bool) -> [String] { ["worktree", lock ? "lock" : "unlock", path] }
    public static let pruneArgs = ["worktree", "prune", "-v"]

    public static func load(in repo: URL) async -> [Worktree] {
        parse((try? await Git.run(listArgs, in: repo)) ?? "")
    }
}
