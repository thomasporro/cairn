import Foundation

/// What the welcome page shows about a repository without running git: its branch, and the main
/// repository when it is a linked worktree. Reads `.git` and `HEAD` directly, so it is cheap per row.
public struct RepositoryHead: Hashable, Sendable {
    /// Branch name, or the short commit id when HEAD is detached.
    public var branch: String
    public var isDetached: Bool
    /// The main repository's folder when this is a linked worktree (`git worktree add`); nil otherwise.
    public var worktreeOf: String?

    public static func read(_ path: String) -> RepositoryHead? {
        let dotGit = URL(fileURLWithPath: path).appendingPathComponent(".git")
        var gitDir = dotGit
        var worktreeOf: String?
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            // Worktrees and submodules have a `.git` file: "gitdir: <path>".
            guard let text = try? String(contentsOf: dotGit, encoding: .utf8),
                  let line = text.split(whereSeparator: \.isNewline).first,
                  line.hasPrefix("gitdir:") else { return nil }
            let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            gitDir = URL(fileURLWithPath: target, relativeTo: URL(fileURLWithPath: path, isDirectory: true))
                .standardizedFileURL
            if let range = gitDir.path.range(of: "/.git/worktrees/") {
                worktreeOf = String(gitDir.path[..<range.lowerBound])
            }
        }
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else { return nil }
        if head.hasPrefix("ref: ") {
            let ref = head.dropFirst("ref: ".count)
            let branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : String(ref)
            return RepositoryHead(branch: branch, isDetached: false, worktreeOf: worktreeOf)
        }
        return RepositoryHead(branch: String(head.prefix(7)), isDetached: true, worktreeOf: worktreeOf)
    }
}
