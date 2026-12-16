import Foundation

public enum InteractiveRebaseAction: String, CaseIterable, Identifiable, Hashable, Sendable {
    case pick
    case reword
    case edit
    case squash
    case fixup
    case drop

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pick: "Pick"
        case .reword: "Reword"
        case .edit: "Edit"
        case .squash: "Squash"
        case .fixup: "Fixup"
        case .drop: "Drop"
        }
    }

    /// Single-letter code written to git-rebase-todo, matching C# InteractiveRebaseJobCollection.WriteTodoList.
    public var todoCode: Character {
        switch self {
        case .pick: "p"
        case .edit: "e"
        case .reword: "r"
        case .squash: "s"
        case .fixup: "f"
        case .drop: "d"
        }
    }

    public var shortcutKey: Character { todoCode }
}

public struct InteractiveRebaseItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let originalOrder: Int
    public let commit: Commit
    public var action: InteractiveRebaseAction
    public var fullMessage: String
    public let originalFullMessage: String
    public var canSquashOrFixup: Bool

    public var subject: String {
        let normalized = fullMessage.replacingOccurrences(of: "\r\n", with: "\n")
        let firstPara = normalized.components(separatedBy: "\n\n").first ?? normalized
        return firstPara.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(
        originalOrder: Int,
        commit: Commit,
        action: InteractiveRebaseAction = .pick,
        fullMessage: String,
        canSquashOrFixup: Bool = true
    ) {
        self.id = commit.sha
        self.originalOrder = originalOrder
        self.commit = commit
        self.action = action
        self.fullMessage = fullMessage
        self.originalFullMessage = fullMessage
        self.canSquashOrFixup = canSquashOrFixup
    }
}

public struct InteractiveRebaseJob: Hashable, Sendable {
    public let sha: String
    public let action: InteractiveRebaseAction
    public let message: String

    public init(sha: String, action: InteractiveRebaseAction, message: String = "") {
        self.sha = sha
        self.action = action
        self.message = message
    }
}

/// Interactive rebase query, todo generation, and execution,
/// mirrors src/Commands/InteractiveRebase.cs, QueryCommitsForInteractiveRebase.cs, and Models/InteractiveRebase.cs.
public enum InteractiveRebaseCommand {
    public static func args(
        onto baseSHA: String,
        autoStash: Bool = true,
        noVerify: Bool = false
    ) -> [String] {
        var result = commentArgs + ["rebase", "-i", "--autosquash"]
        if autoStash { result.append("--autostash") }
        if noVerify { result.append("--no-verify") }
        result.append(baseSHA)
        return result
    }

    /// Generates git-rebase-todo lines matching C# `InteractiveRebaseJobCollection.WriteTodoList`.
    /// `jobs` are ordered oldest-first (execution order).
    public static func generateTodo(jobs: [InteractiveRebaseJob]) -> String {
        jobs.map { "\($0.action.todoCode) \($0.sha)\n" }.joined()
    }

    /// Normalizes display-ordered items (newest first, index 0 = top) so the oldest non-dropped
    /// commit cannot be Squash or Fixup (matches C# `InteractiveRebase.UpdateItems`).
    public static func normalize(_ items: inout [InteractiveRebaseItem]) {
        var hasValidParent = false
        for i in stride(from: items.count - 1, through: 0, by: -1) {
            if hasValidParent {
                items[i].canSquashOrFixup = true
            } else {
                items[i].canSquashOrFixup = false
                if items[i].action == .squash || items[i].action == .fixup {
                    items[i].action = .pick
                }
                hasValidParent = items[i].action != .drop
            }
        }
    }

    /// Converts newest-first UI items into oldest-first execution jobs.
    public static func buildJobs(from displayItems: [InteractiveRebaseItem]) -> [InteractiveRebaseJob] {
        displayItems.reversed().map {
            InteractiveRebaseJob(sha: $0.commit.sha, action: $0.action, message: $0.fullMessage)
        }
    }

    public static func loadCommits(onto baseSHA: String, in repo: URL) async throws -> [InteractiveRebaseItem] {
        let boundary = "-----SOURCEGIT-IR-\(UUID().uuidString)-----"
        let out = try await Git.run(
            [
                "log", "--topo-order", "--cherry-pick", "--right-only", "--no-merges",
                "--no-show-signature",
                "--format=%H%x00%P%x00%D%x00%aN%x00%aE%x00%at%x00%s%x00%B%x00\(boundary)",
                "\(baseSHA)...HEAD",
            ],
            in: repo
        )
        let records = out.components(separatedBy: boundary)
        var parsed: [(Commit, String)] = []
        for raw in records {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\0", maxSplits: 7, omittingEmptySubsequences: false)
            guard fields.count >= 8 else { continue }
            let sha = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let parents = fields[1].isEmpty ? [] : fields[1].split(separator: " ").map(String.init)
            let refs = fields[2].isEmpty ? [] : fields[2].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let author = String(fields[3])
            let email = String(fields[4])
            let timestamp = TimeInterval(fields[5]) ?? 0
            let subject = String(fields[6])
            let fullMsg = String(fields[7]).trimmingCharacters(in: .newlines)
            let commit = Commit(
                sha: sha,
                parents: parents,
                refs: refs,
                author: author,
                email: email,
                date: Date(timeIntervalSince1970: timestamp),
                subject: subject
            )
            parsed.append((commit, fullMsg))
        }

        var items = parsed.enumerated().map { idx, pair in
            var action: InteractiveRebaseAction = .pick
            if pair.0.subject.hasPrefix("fixup! ") {
                action = .fixup
            } else if pair.0.subject.hasPrefix("squash! ") {
                action = .squash
            }
            return InteractiveRebaseItem(
                originalOrder: parsed.count - idx,
                commit: pair.0,
                action: action,
                fullMessage: pair.1
            )
        }
        normalize(&items)
        return items
    }

    public static func start(
        onto baseSHA: String,
        jobs: [InteractiveRebaseJob],
        autoStash: Bool = true,
        noVerify: Bool = false,
        in repo: URL
    ) async throws {
        let fm = FileManager.default
        let dir = stateDirectory(in: repo)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { cleanUpIfFinished(in: repo) }

        try generateTodo(jobs: jobs).write(to: dir.appendingPathComponent("todo"), atomically: true, encoding: .utf8)
        for job in jobs where !job.message.isEmpty && (job.action == .reword || job.action == .edit || job.action == .squash) {
            try job.message.write(to: dir.appendingPathComponent("\(job.sha).msg"), atomically: true, encoding: .utf8)
        }
        try writeScript("cp \"$(dirname \"$0\")/todo\" \"$1\"", to: dir.appendingPathComponent("seq.sh"))
        try writeScript("""
        DIR=$(dirname "$0")
        SHA=$(tail -n 1 "$DIR/../rebase-merge/done" | awk '{print $2}')
        if [ -f "$DIR/$SHA.msg" ]; then cp "$DIR/$SHA.msg" "$1"; fi
        """, to: dir.appendingPathComponent("msg.sh"))

        _ = try await Git.run(
            args(onto: baseSHA, autoStash: autoStash, noVerify: noVerify),
            in: repo,
            extraEnv: [
                "GIT_SEQUENCE_EDITOR": shellQuoted(dir.appendingPathComponent("seq.sh").path),
                "GIT_EDITOR": editor(in: repo),
            ]
        )
    }

    private static let commentArgs = ["-c", "core.commentChar=^", "-c", "core.commentString=±"]

    /// Messages typed before the rebase live next to git's own state, because a conflict or an
    /// `edit` stop ends this process step and later commits still need them.
    private static func stateDirectory(in repo: URL) -> URL {
        InProgressCommand.resolveGitDir(in: repo).appendingPathComponent("cairn-rebase")
    }

    private static func editor(in repo: URL) -> String {
        let script = stateDirectory(in: repo).appendingPathComponent("msg.sh").path
        return FileManager.default.fileExists(atPath: script) ? shellQuoted(script) : "true"
    }

    /// Runs `rebase --continue` / `--skip` with the stored messages.
    /// - Parameter messageEdited: the user typed a new message for the stopped commit, so drop the stored one.
    static func resume(_ args: [String], messageEdited: Bool, in repo: URL) async throws {
        defer { cleanUpIfFinished(in: repo) }
        let editor = editor(in: repo)
        guard editor != "true" else {
            _ = try await Git.run(args, in: repo, extraEnv: ["GIT_EDITOR": "true"])
            return
        }
        if messageEdited {
            let done = InProgressCommand.resolveGitDir(in: repo).appendingPathComponent("rebase-merge/done")
            if let text = try? String(contentsOf: done, encoding: .utf8),
               let sha = text.gitLines().last?.split(separator: " ").dropFirst().first {
                try? FileManager.default.removeItem(at: stateDirectory(in: repo).appendingPathComponent("\(sha).msg"))
            }
        }
        _ = try await Git.run(commentArgs + args, in: repo, extraEnv: ["GIT_EDITOR": editor])
    }

    static func cleanUpIfFinished(in repo: URL) {
        let rebase = InProgressCommand.resolveGitDir(in: repo).appendingPathComponent("rebase-merge")
        guard !FileManager.default.fileExists(atPath: rebase.path) else { return }
        try? FileManager.default.removeItem(at: stateDirectory(in: repo))
    }

    private static func writeScript(_ body: String, to url: URL) throws {
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Git hands the editor setting to a shell.
    private static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
