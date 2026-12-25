import Foundation

/// What a git command is about to lose, so Recover Lost Work can save a copy first. Not in C#.
public struct RecoveryPlan: Equatable, Sendable {
    public enum Files: Equatable, Sendable {
        case none
        /// Paths relative to the worktree's top folder.
        case paths([String])
        case all
    }

    /// A commit that leaves the repository, and what Restore makes of it.
    public struct Ref: Equatable, Sendable {
        /// What `rev-parse` resolves: `refs/heads/x`, `HEAD`, `stash@{1}`.
        public var rev: String
        /// Branch name Restore creates; empty for a stash, which goes back on the stash list.
        public var restoreAs: String

        public init(rev: String, restoreAs: String) {
            self.rev = rev
            self.restoreAs = restoreAs
        }
    }

    public var title: String
    public var files: Files
    public var refs: [Ref]
    /// `stash clear`: every stash.
    public var allStashes: Bool
    /// The worktree to save when it is not the folder git runs in (`worktree remove`).
    public var worktree: String?

    public init(title: String, files: Files = .none, refs: [Ref] = [], allStashes: Bool = false, worktree: String? = nil) {
        self.title = title
        self.files = files
        self.refs = refs
        self.allStashes = allStashes
        self.worktree = worktree
    }

    /// The plan for `git <args>`, or nil when the command loses nothing.
    public static func parse(_ args: [String]) -> RecoveryPlan? {
        var rest = args[...]
        while let first = rest.first, first.hasPrefix("-") {
            rest = rest.dropFirst()
            if first == "-c" || first == "-C" { rest = rest.dropFirst() }
        }
        guard let command = rest.first else { return nil }
        let words = Array(rest.dropFirst())
        let beforeDash = Array(words.prefix { $0 != "--" })
        let afterDash = words.firstIndex(of: "--").map { Array(words[($0 + 1)...]) } ?? []
        let flags = beforeDash.filter { $0.hasPrefix("-") }
        let positionals = beforeDash.filter { !$0.hasPrefix("-") }
        func has(_ names: String...) -> Bool { flags.contains { names.contains($0) } }
        func value(after flag: String) -> String? {
            guard let i = beforeDash.firstIndex(of: flag), i + 1 < beforeDash.count else { return nil }
            return beforeDash[i + 1]
        }

        switch command {
        case "restore":
            guard has("--worktree", "-W") else { return nil }
            return RecoveryPlan(title: "Discard Changes", files: .paths(pathspecs(flags, afterDash.isEmpty ? positionals : afterDash)))

        case "checkout", "switch":
            let force = has("--force", "-f", "--discard-changes")
            if let name = value(after: "-B") ?? value(after: "-C") {
                return RecoveryPlan(title: "Overwrite Branch \(name)", files: force ? .all : .none,
                                    refs: [Ref(rev: "refs/heads/\(name)", restoreAs: "\(name)-before-overwrite")])
            }
            if force { return RecoveryPlan(title: "Switch Branch, Discarding Changes", files: .all) }
            let paths = pathspecs(flags, afterDash)
            if command == "checkout", !paths.isEmpty { return RecoveryPlan(title: "Replace Files", files: .paths(paths)) }
            return nil

        case "reset":
            guard has("--hard") else { return nil }
            let target = positionals.first.map { String($0.prefix(10)) } ?? "HEAD"
            return RecoveryPlan(title: "Reset --hard to \(target)", files: .all, refs: [Ref(rev: "HEAD", restoreAs: "")])

        case "clean":
            let short = flags.filter { !$0.hasPrefix("--") }
            // `-X` alone removes ignored files only, and those are never saved.
            if short.contains(where: { $0.contains("X") }), !short.contains(where: { $0.contains("x") }) { return nil }
            return RecoveryPlan(title: "Delete Untracked Files", files: .all)

        case "branch":
            if has("-d", "-D", "--delete") {
                let remote = has("-r", "--remotes")
                guard !positionals.isEmpty else { return nil }
                let refs = positionals.map { name in
                    remote
                        ? Ref(rev: "refs/remotes/\(name)", restoreAs: name.split(separator: "/", maxSplits: 1).last.map(String.init) ?? name)
                        : Ref(rev: "refs/heads/\(name)", restoreAs: name)
                }
                let title = positionals.count == 1 ? "Delete Branch \(positionals[0])" : "Delete \(positionals.count) Branches"
                return RecoveryPlan(title: title, refs: refs)
            }
            if has("-f", "--force"), let name = positionals.first {
                return RecoveryPlan(title: "Overwrite Branch \(name)",
                                    refs: [Ref(rev: "refs/heads/\(name)", restoreAs: "\(name)-before-overwrite")])
            }
            return nil

        case "stash":
            switch positionals.first {
            case "drop":
                let name = positionals.dropFirst().first ?? "stash@{0}"
                return RecoveryPlan(title: "Drop Stash", refs: [Ref(rev: name, restoreAs: "")])
            case "clear":
                return RecoveryPlan(title: "Delete All Stashes", allStashes: true)
            default:
                return nil
            }

        case "worktree":
            guard positionals.first == "remove", has("-f", "--force"), positionals.count > 1 else { return nil }
            let path = positionals[1]
            return RecoveryPlan(title: "Remove Worktree \((path as NSString).lastPathComponent)", files: .all, worktree: path)

        case "push":
            guard positionals.count > 1 else { return nil }
            let remote = positionals[0]
            let forced = has("--force", "-f", "--force-with-lease") || flags.contains { $0.hasPrefix("--force-with-lease=") }
            let deleting = has("--delete", "-d")
            var refs: [Ref] = []
            var anyForced = forced, anyDeleted = deleting
            for spec in positionals.dropFirst() {
                let plus = spec.hasPrefix("+")
                let body = plus ? String(spec.dropFirst()) : spec
                let parts = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let destination = parts.count == 2 ? parts[1] : parts[0]
                if parts.count == 2, parts[0].isEmpty { anyDeleted = true }
                anyForced = anyForced || plus
                let name = destination.hasPrefix("refs/heads/") ? String(destination.dropFirst("refs/heads/".count)) : destination
                guard !name.hasPrefix("refs/") else { continue }
                refs.append(Ref(rev: "refs/remotes/\(remote)/\(name)", restoreAs: "\(name)-before-push"))
            }
            guard anyForced || anyDeleted, !refs.isEmpty else { return nil }
            let names = refs.map { $0.rev.replacingOccurrences(of: "refs/remotes/", with: "") }.joined(separator: ", ")
            return RecoveryPlan(title: anyDeleted ? "Delete Remote Branch \(names)" : "Force Push \(names)", refs: refs)

        case "apply":
            guard has("--reverse", "-R"), !has("--cached"), let patch = positionals.last else { return nil }
            let paths = patchPaths(patch)
            return RecoveryPlan(title: "Discard Lines", files: paths.isEmpty ? .all : .paths(paths))

        case "merge", "rebase", "cherry-pick", "revert", "am":
            guard has("--abort") else { return nil }
            let name = ["merge": "Merge", "rebase": "Rebase", "cherry-pick": "Cherry-Pick", "revert": "Revert", "am": "Patch"][command] ?? command
            return RecoveryPlan(title: "Abort \(name)", files: .all)

        default:
            return nil
        }
    }

    /// Paths from `--pathspec-from-file`, else the words given.
    private static func pathspecs(_ flags: [String], _ words: [String]) -> [String] {
        guard let flag = flags.first(where: { $0.hasPrefix("--pathspec-from-file=") }) else { return words }
        let file = String(flag.dropFirst("--pathspec-from-file=".count))
        guard let data = FileManager.default.contents(atPath: file) else { return words }
        let separator: UInt8 = flags.contains("--pathspec-file-nul") ? 0 : 10
        return data.split(separator: separator).map { String(decoding: $0, as: UTF8.self) }.filter { !$0.isEmpty }
    }

    /// Files a patch touches, from its `--- a/` and `+++ b/` lines.
    static func patchPaths(_ patchFile: String) -> [String] {
        guard let text = try? String(contentsOfFile: patchFile, encoding: .utf8) else { return [] }
        var paths: [String] = []
        for line in text.split(separator: "\n") {
            for prefix in ["--- a/", "+++ b/"] where line.hasPrefix(prefix) {
                let path = String(line.dropFirst(prefix.count))
                if !paths.contains(path) { paths.append(path) }
            }
        }
        return paths
    }
}

/// One saved copy: files of a worktree, commits that left the repository, or both.
public struct RecoverySnapshot: Identifiable, Hashable, Sendable {
    public struct SavedRef: Codable, Hashable, Sendable {
        public let rev: String
        public let sha: String
        public let restoreAs: String
        /// A stash's message.
        public var subject: String?
    }

    public struct SkippedFile: Codable, Hashable, Sendable {
        public let path: String
        public let size: Int64
    }

    public let id: String
    public let commit: String
    public let date: Date
    public let title: String
    /// The worktree the files came from.
    public let worktree: String
    public let branch: String?
    public let head: String?
    /// The paths saved, or nil for the whole worktree.
    public let paths: [String]?
    public let hasFiles: Bool
    public let refs: [SavedRef]
    /// Files left out because they were too big.
    public let skipped: [SkippedFile]
}

/// A saved file, compared with the file on disk now.
public struct RecoveryDiffSource: Hashable, Sendable {
    public let store: String
    public let commit: String
    public let worktree: String
    public let path: String

    public init(store: String, commit: String, worktree: String, path: String) {
        self.store = store
        self.commit = commit
        self.worktree = worktree
        self.path = path
    }
}

/// Recover Lost Work: before an action that can lose work, saves a copy in a hidden bare repository
/// under Application Support, one per repository. Nothing is written to the user's `.git`.
///
/// The store borrows the user's objects (`objects/info/alternates`), so a copy costs only what is
/// not committed. Whatever the user's branches and tags do not reach is copied into the store's own
/// pack right away, so `git gc --prune=now` in the repository cannot break a copy. Gitignored files
/// and files over `Settings.maxFileSize` are never saved.
public final class RecoveryStore: @unchecked Sendable {
    public struct Settings: Equatable, Sendable {
        public var isEnabled = false
        public var retentionDays = 7
        public var maxFileSize: Int64 = 50 * 1024 * 1024
        public var maxStoreSize: Int64 = 1024 * 1024 * 1024
        /// `prepare` writes nothing when the changed files are larger than this together.
        public var maxPrepareSize: Int64 = 200 * 1024 * 1024
        public var timeout: Duration = .seconds(5)

        public init() {}
    }

    public static let shared = RecoveryStore()
    /// Posted on the main queue after a copy is saved; `object` is the `RecoverySnapshot`.
    public static let didSave = Notification.Name("CairnRecoverySnapshotSaved")
    public static let retentionChoices = [1, 3, 7, 14]

    /// Inside the store's own commands: never saved again, and hidden in the Command Log.
    @TaskLocal public static var isInternal = false
    /// A copy already covers the commands run in here.
    @TaskLocal static var isCovered = false
    /// The store the git commands of this task save into instead of `shared`: tests, which run in parallel.
    @TaskLocal public static var override: RecoveryStore?

    /// The store git commands save into right now.
    public static var active: RecoveryStore { override ?? shared }

    public static var defaultRoot: URL {
        RecentRepositoryStore.defaultFileURL.deletingLastPathComponent().appendingPathComponent("Snapshots", isDirectory: true)
    }

    private let lock = NSLock()
    private var _settings = Settings()
    private var _root: URL
    private var _onFailure: (@Sendable (String, String) async -> Bool)?
    private var tail: Task<Void, Never>?
    private var warming: Task<Void, Error>?

    public init(root: URL = RecoveryStore.defaultRoot, settings: Settings = Settings()) {
        _root = root
        _settings = settings
    }

    public var settings: Settings {
        get { lock.withLock { _settings } }
        set { lock.withLock { _settings = newValue } }
    }

    public var root: URL {
        get { lock.withLock { _root } }
        set { lock.withLock { _root = newValue } }
    }

    /// Asked with the action's title and the reason when no copy could be saved. True goes on without one.
    public var onFailure: (@Sendable (String, String) async -> Bool)? {
        get { lock.withLock { _onFailure } }
        set { lock.withLock { _onFailure = newValue } }
    }

    // MARK: - Saving

    /// Called by `Git` before every command.
    static func beforeRunning(_ args: [String], in dir: URL) async throws {
        let store = active
        guard !isInternal, !isCovered, store.settings.isEnabled, let plan = RecoveryPlan.parse(args) else { return }
        try await store.protect(plan, in: dir)
    }

    /// Saves a copy for `plan`, then runs `body`; the git commands in `body` save nothing more.
    public func withSnapshot<T: Sendable>(_ plan: RecoveryPlan, in dir: URL, _ body: () async throws -> T) async throws -> T {
        if !Self.isInternal, !Self.isCovered, settings.isEnabled { try await protect(plan, in: dir) }
        return try await Self.$isCovered.withValue(true) { try await body() }
    }

    /// Saves a copy within `settings.timeout`; when that fails, `onFailure` decides whether the action goes on.
    func protect(_ plan: RecoveryPlan, in dir: URL) async throws {
        lock.withLock { warming }?.cancel()
        do {
            _ = try await captureWithTimeout(plan, in: dir)
        } catch {
            try Task.checkCancellation()
            let reason = error is TimeoutError ? "Saving took longer than \(settings.timeout.components.seconds) seconds."
                : "\(error)"
            if await onFailure?(plan.title, reason) ?? true { return }
            throw GitError(message: "Cancelled: Cairn could not save a copy of your changes first.")
        }
    }

    struct TimeoutError: Error {}

    private func captureWithTimeout(_ plan: RecoveryPlan, in dir: URL) async throws -> RecoverySnapshot? {
        let limit = settings.timeout
        return try await withThrowingTaskGroup(of: RecoverySnapshot?.self) { group in
            group.addTask { try await self.capture(plan, in: dir) }
            group.addTask {
                try await Task.sleep(for: limit)
                throw TimeoutError()
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    /// Writes the worktree's files into the store in the background, so the next copy only writes what
    /// changed since: the first copy of 3,500 changed files took 5.6 s, over `timeout`, and 1.4 s once
    /// the files were in the store. Saves no copy itself; the next copy cancels it.
    public func prepare(in dir: URL) {
        guard settings.isEnabled else { return }
        // Joins the queue now, so a copy asked for right after waits for it or cancels it.
        let task = enqueue(priority: .background) { [self] in
            try Task.checkCancellation()
            try await Self.$isInternal.withValue(true) {
                guard let repo = await RepoInfo.load(dir) else { return }
                _ = try await self.saveFiles(.all, repo: repo, store: try await self.openStore(for: repo),
                                             maxTotalSize: self.settings.maxPrepareSize)
            }
        }
        lock.withLock {
            warming?.cancel()
            warming = task
        }
    }

    /// Saves a copy now, or returns nil when there is nothing to save or `dir` is not a repository.
    @discardableResult
    public func capture(_ plan: RecoveryPlan, in dir: URL, date: Date = Date()) async throws -> RecoverySnapshot? {
        let snapshot = try await serialized {
            try await Self.$isInternal.withValue(true) { try await self.captureNow(plan, in: dir, date: date) }
        }
        if let snapshot {
            await MainActor.run { NotificationCenter.default.post(name: Self.didSave, object: snapshot) }
        }
        return snapshot
    }

    private func captureNow(_ plan: RecoveryPlan, in dir: URL, date: Date) async throws -> RecoverySnapshot? {
        let target = plan.worktree.map { URL(fileURLWithPath: $0, relativeTo: dir).standardizedFileURL } ?? dir
        guard let repo = await RepoInfo.load(target) else { return nil }
        let store = try await openStore(for: repo)
        var meta = Meta(title: plan.title, worktree: repo.top.path, branch: repo.branch, head: repo.head)

        var parents: [String] = []
        var tree: String?
        if plan.files != .none {
            let files = try await saveFiles(plan.files, repo: repo, store: store)
            tree = files.tree
            parents.append(files.staged)
            meta.paths = files.paths
            meta.skipped = files.skipped
            meta.hasFiles = true
        }
        meta.refs = await resolveRefs(plan, in: target)
        for ref in meta.refs where !parents.contains(ref.sha) { parents.append(ref.sha) }
        guard meta.hasFiles || !meta.refs.isEmpty else { return nil }

        let storeEnv = env(store)
        if tree == nil { tree = try await run(["mktree"], store: storeEnv, input: "") }
        let message = plan.title + "\n\n" + String(decoding: try JSONEncoder().encode(meta), as: UTF8.self)
        let commit = try await run(["commit-tree", tree ?? ""] + parents.flatMap { ["-p", $0] } + ["-F", "-"],
                                   store: storeEnv, input: message, date: date)
        let id = "\(Int64(date.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6).lowercased())"
        _ = try await run(["update-ref", "refs/snapshots/\(id)", commit], store: storeEnv)

        // Copy in what the repository itself does not keep: new files, and commits only `plan.refs` reached.
        let excluded = Set(meta.refs.map(\.rev).filter { $0.hasPrefix("refs/") } + (plan.allStashes || meta.refs.contains { $0.rev.hasPrefix("stash@") } ? ["refs/stash"] : []))
        try await packUnprotected([commit], repo: repo.commonDir, excluding: excluded, store: store)

        try await pruneNow(store)
        return RecoverySnapshot(id: id, commit: commit, date: date, title: plan.title, worktree: meta.worktree,
                                branch: meta.branch, head: meta.head, paths: meta.paths, hasFiles: meta.hasFiles,
                                refs: meta.refs, skipped: meta.skipped)
    }

    /// The index as it was (`staged`) and the worktree's files on top of it (`tree`).
    private func saveFiles(_ files: RecoveryPlan.Files, repo: RepoInfo, store: URL, maxTotalSize: Int64 = .max)
        async throws -> (tree: String, staged: String, paths: [String]?, skipped: [RecoverySnapshot.SkippedFile]) {
        let index = store.appendingPathComponent("cairn-\(UUID().uuidString).index")
        defer { try? FileManager.default.removeItem(at: index) }
        let wtEnv = env(store, workTree: repo.top, index: index)

        var staged: String
        do {
            if FileManager.default.fileExists(atPath: repo.index.path) {
                try FileManager.default.copyItem(at: repo.index, to: index)
            }
            staged = try await run(["write-tree"], store: wtEnv, in: repo.top)
        } catch {
            // Conflicts, or a split index whose shared part lives in the user's `.git`: start from HEAD.
            try? FileManager.default.removeItem(at: index)
            if let head = repo.head { _ = try await run(["read-tree", head], store: wtEnv, in: repo.top) }
            staged = try await run(["write-tree"], store: wtEnv, in: repo.top)
        }
        // A child of HEAD: `rev-list ^HEAD` then knows which objects HEAD already keeps. Without it,
        // every copy packed the whole tree (20 000 files: 2.6 s and 4 MB instead of 0.2 s and a few KB).
        let stagedCommit = try await run(["commit-tree", staged] + (repo.head.map { ["-p", $0] } ?? []) + ["-m", "index"],
                                         store: wtEnv, input: nil)

        let scope: [String]
        switch files {
        case .none: scope = []
        case .all: scope = ["."]
        case .paths(let paths): scope = paths
        }
        // Tagged listing: `H` tracked, `C` changed, `?` untracked. Only what changed can be too big.
        let listArgs = ["--literal-pathspecs", "ls-files", "-z", "-t", "-m", "-o", "--exclude-standard"]
            + (files == .all ? [] : ["-c"]) + ["--"] + scope
        let listed = try await runData(listArgs, store: wtEnv, in: repo.top)
        var known = Set<String>()
        var skipped: [RecoverySnapshot.SkippedFile] = []
        let limit = settings.maxFileSize
        var totalSize: Int64 = 0
        for entry in listed.split(separator: 0) {
            let line = String(decoding: entry, as: UTF8.self)
            guard line.count > 2 else { continue }
            let tag = line.prefix(1), path = String(line.dropFirst(2))
            let isFirst = known.insert(path).inserted
            guard tag == "C" || tag == "?" else { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: repo.top.appendingPathComponent(path).path)
            guard (attrs?[.type] as? FileAttributeType) == .typeRegular, let size = (attrs?[.size] as? NSNumber)?.int64Value else { continue }
            if size <= limit {
                if isFirst { totalSize += size }
                if totalSize > maxTotalSize { throw CancellationError() }
            } else if !skipped.contains(where: { $0.path == path }) {
                skipped.append(.init(path: path, size: size))
            }
        }

        // A path git knows nothing of would fail the whole `add`.
        let paths: [String]
        if files == .all {
            paths = ["."]
        } else {
            paths = scope.filter { p in
                let dir = p.hasSuffix("/") ? p : p + "/"
                return known.contains(p) || known.contains { $0.hasPrefix(dir) }
            }
        }
        if !paths.isEmpty {
            let specs = paths.map { $0 == "." ? "." : ":(literal)\($0)" } + skipped.map { ":(exclude,literal)\($0.path)" }
            let specFile = store.appendingPathComponent("cairn-\(UUID().uuidString).pathspec")
            defer { try? FileManager.default.removeItem(at: specFile) }
            try Data((specs.joined(separator: "\0") + "\0").utf8).write(to: specFile)
            _ = try await run(["add", "-A", "--ignore-errors", "--pathspec-from-file=\(specFile.path)", "--pathspec-file-nul"],
                              store: wtEnv, in: repo.top)
        }
        let tree = try await run(["write-tree"], store: wtEnv, in: repo.top)
        return (tree, stagedCommit, files == .all ? nil : scope, skipped)
    }

    private func resolveRefs(_ plan: RecoveryPlan, in dir: URL) async -> [RecoverySnapshot.SavedRef] {
        var saved: [RecoverySnapshot.SavedRef] = []
        let needsStashes = plan.allStashes || plan.refs.contains { $0.rev.hasPrefix("stash@") }
        let stashes: [(sha: String, subject: String)] = needsStashes
            ? ((try? await Git.run(["log", "-g", "--format=%H%x00%gs", "refs/stash"], in: dir)) ?? "")
                .split(separator: "\n").compactMap { line in
                    let parts = line.split(separator: "\0", maxSplits: 1).map(String.init)
                    return parts.count == 2 ? (parts[0], parts[1]) : nil
                }
            : []
        if plan.allStashes {
            for (i, stash) in stashes.enumerated() {
                saved.append(.init(rev: "stash@{\(i)}", sha: stash.sha, restoreAs: "", subject: stash.subject))
            }
        }
        for ref in plan.refs {
            if ref.rev.hasPrefix("stash@{"), let n = Int(ref.rev.dropFirst(7).dropLast()), n < stashes.count {
                saved.append(.init(rev: ref.rev, sha: stashes[n].sha, restoreAs: "", subject: stashes[n].subject))
                continue
            }
            guard let sha = try? await Git.run(["rev-parse", "--verify", "-q", "\(ref.rev)^{commit}"], in: dir)
                .trimmingCharacters(in: .whitespacesAndNewlines), !sha.isEmpty else { continue }
            var restoreAs = ref.restoreAs
            if ref.rev == "HEAD" {
                let branch = (try? await Git.run(["symbolic-ref", "-q", "--short", "HEAD"], in: dir))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                restoreAs = "\(branch.flatMap { $0.isEmpty ? nil : $0 } ?? "detached")-before-reset"
            }
            saved.append(.init(rev: ref.rev, sha: sha, restoreAs: restoreAs, subject: nil))
        }
        return saved
    }

    /// Packs every object `commits` reach that the repository's branches and tags do not.
    @discardableResult
    private func packUnprotected(_ commits: [String], repo commonDir: URL, excluding: Set<String>, store: URL) async throws -> Bool {
        let storeEnv = env(store)
        var input = commits.joined(separator: "\n") + "\n"
        if FileManager.default.fileExists(atPath: commonDir.path) {
            let refs = (try? await Git.run(["for-each-ref", "--format=%(objectname) %(refname)"], in: commonDir)) ?? ""
            for line in refs.split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2, !excluding.contains(parts[1]) { input += "^\(parts[0])\n" }
            }
        }
        let objects = try await runData(["rev-list", "--objects", "--stdin"], store: storeEnv, input: input)
        if !objects.isEmpty {
            _ = try await run(["pack-objects", "-q", store.appendingPathComponent("objects/pack/pack").path],
                              store: storeEnv, input: String(decoding: objects, as: UTF8.self))
        }
        _ = try await run(["prune-packed"], store: storeEnv)
        return !objects.isEmpty
    }

    // MARK: - Reading

    /// Copies saved for the repository `dir` belongs to, newest first.
    public func snapshots(forRepoAt dir: URL) async -> [RecoverySnapshot] {
        guard let repo = await RepoInfo.load(dir) else { return [] }
        let store = storeURL(for: repo.commonDir)
        guard FileManager.default.fileExists(atPath: store.path) else { return [] }
        let format = "%(refname:lstrip=2)%00%(objectname)%00%(committerdate:unix)%00%(contents)%1e"
        guard let out = try? await Self.$isInternal.withValue(true, operation: {
            try await run(["for-each-ref", "--format=\(format)", "refs/snapshots/"], store: env(store))
        }) else { return [] }
        return out.split(separator: "\u{1e}").compactMap { record -> RecoverySnapshot? in
            let fields = record.trimmingCharacters(in: .newlines).split(separator: "\0", maxSplits: 3, omittingEmptySubsequences: false)
            guard fields.count == 4, let seconds = Double(fields[2]),
                  let json = fields[3].firstRange(of: "\n\n").map({ fields[3][$0.upperBound...] }),
                  let meta = try? JSONDecoder().decode(Meta.self, from: Data(json.utf8)) else { return nil }
            let date = Int64(fields[0].prefix { $0 != "-" }).map { Date(timeIntervalSince1970: Double($0) / 1000) }
                ?? Date(timeIntervalSince1970: seconds)
            return RecoverySnapshot(id: String(fields[0]), commit: String(fields[1]), date: date, title: meta.title,
                                    worktree: meta.worktree, branch: meta.branch, head: meta.head, paths: meta.paths,
                                    hasFiles: meta.hasFiles, refs: meta.refs, skipped: meta.skipped)
        }
        .sorted { $0.date > $1.date }
    }

    /// The saved files that Restore can bring back: new or changed since the commit checked out then.
    public func files(of snapshot: RecoverySnapshot, forRepoAt dir: URL) async -> [FileChange] {
        guard snapshot.hasFiles, let repo = await RepoInfo.load(dir) else { return [] }
        let store = storeURL(for: repo.commonDir)
        let base = snapshot.head ?? TextDiffCommand.emptyTree(for: snapshot.commit)
        guard let out = try? await Self.$isInternal.withValue(true, operation: {
            try await runData(["diff-tree", "-r", "-z", "--no-renames", "--name-status", base, snapshot.commit], store: env(store))
        }) else { return [] }
        let fields = out.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var result: [FileChange] = []
        var i = 0
        while i + 1 < fields.count {
            let status = fields[i], path = fields[i + 1]
            i += 2
            guard status != "D", Self.inScope(path, snapshot.paths) else { continue }
            result.append(FileChange(status: status, path: path))
        }
        return result
    }

    static func inScope(_ path: String, _ scope: [String]?) -> Bool {
        guard let scope else { return true }
        return scope.contains { $0 == path || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    /// What a saved file looks like next to the file on disk now: old is the disk, new is the copy.
    public func diffSource(_ path: String, in snapshot: RecoverySnapshot, forRepoAt dir: URL) async -> RecoveryDiffSource? {
        guard let repo = await RepoInfo.load(dir) else { return nil }
        return RecoveryDiffSource(store: storeURL(for: repo.commonDir).path, commit: snapshot.commit, worktree: snapshot.worktree, path: path)
    }

    /// Loads the diff for `source`; `TextDiffCommand.load` calls this.
    static func loadDiff(_ source: RecoveryDiffSource, contextLines: Int, ignoreWhitespace: Bool, allowLarge: Bool) async -> DiffResult {
        await $isInternal.withValue(true) {
            let store = URL(fileURLWithPath: source.store)
            let storeEnv = shared.env(store)
            let file = URL(fileURLWithPath: source.worktree).appendingPathComponent(source.path)
            let current: String?
            if FileManager.default.fileExists(atPath: file.path) {
                current = try? await shared.run(["hash-object", "-w", "--no-filters", "--", file.path], store: storeEnv)
            } else {
                current = try? await shared.run(["hash-object", "-w", "--stdin"], store: storeEnv, input: "")
            }
            guard let current,
                  let saved = try? await shared.run(["rev-parse", "\(source.commit):\(source.path)"], store: storeEnv),
                  let output = try? await Git.runCapture(
                      ["diff", "--no-color", "--no-ext-diff", "--full-index", "--patch", "--unified=\(contextLines)"]
                          + (ignoreWhitespace ? ["--ignore-space-change", "--ignore-blank-lines"] : []) + [current, saved],
                      in: store, extraEnv: storeEnv)
            else { return DiffResult() }
            var result = TextDiffCommand.parse(output.stdoutData, maxBytes: allowLarge ? nil : TextDiffCommand.defaultMaxBytes)
            result.textDiff = result.textDiff?.separatingHunks(contextLines: contextLines)
            if result.isBinary {
                func size(_ sha: String) async -> Int64 {
                    Int64((try? await shared.run(["cat-file", "-s", sha], store: storeEnv)) ?? "") ?? 0
                }
                result.binaryInfo = BinaryDiffInfo(oldSize: await size(current), newSize: await size(saved))
            }
            return result
        }
    }

    /// A saved file's bytes, for Save As.
    public func contents(of path: String, in snapshot: RecoverySnapshot, staged: Bool = false, forRepoAt dir: URL) async throws -> Data {
        guard let repo = await RepoInfo.load(dir) else { throw GitError(message: "Not a git repository.") }
        let storeEnv = env(storeURL(for: repo.commonDir))
        let source = staged ? "\(snapshot.commit)^1" : snapshot.commit
        return try await Self.$isInternal.withValue(true) {
            try await runData(["cat-file", "blob", "\(source):\(path)"], store: storeEnv)
        }
    }

    // MARK: - Restoring

    /// Writes saved files back into `worktree`, without touching its index or HEAD. Saves a copy of
    /// what they replace first, so a Restore can be undone too. `staged` takes the version in the index.
    public func restore(_ paths: [String], from snapshot: RecoverySnapshot, staged: Bool = false, into worktree: URL) async throws {
        guard !paths.isEmpty else { return }
        guard let repo = await RepoInfo.load(worktree) else { throw GitError(message: "\(worktree.path) is not a git worktree.") }
        let store = storeURL(for: repo.commonDir)
        try await withSnapshot(RecoveryPlan(title: "Before Restore", files: .paths(paths)), in: repo.top) {
            let index = store.appendingPathComponent("cairn-\(UUID().uuidString).index")
            let specFile = store.appendingPathComponent("cairn-\(UUID().uuidString).pathspec")
            defer {
                try? FileManager.default.removeItem(at: index)
                try? FileManager.default.removeItem(at: specFile)
            }
            try Data((paths.joined(separator: "\0") + "\0").utf8).write(to: specFile)
            let source = staged ? "\(snapshot.commit)^1" : snapshot.commit
            _ = try await run(["--literal-pathspecs", "checkout", source, "--pathspec-from-file=\(specFile.path)", "--pathspec-file-nul"],
                              store: env(store, workTree: repo.top, index: index), in: repo.top)
        }
    }

    /// Puts a saved branch or stash back: a branch named `name`, or the stash on the stash list.
    public func restore(_ ref: RecoverySnapshot.SavedRef, as name: String, in dir: URL) async throws {
        guard let repo = await RepoInfo.load(dir) else { throw GitError(message: "Not a git repository.") }
        let store = storeURL(for: repo.commonDir)
        if (try? await Git.run(["cat-file", "-e", "\(ref.sha)^{commit}"], in: dir)) == nil {
            _ = try await Git.run(["fetch", "--no-tags", "--no-write-fetch-head", "--quiet", store.path, ref.sha], in: dir)
        }
        if ref.restoreAs.isEmpty {
            _ = try await Git.run(["stash", "store", "-m", ref.subject ?? "Recovered stash", ref.sha], in: dir)
        } else {
            _ = try await Git.run(["branch", name, ref.sha], in: dir)
        }
    }

    // MARK: - Space

    /// Bytes on disk for the repository `dir` belongs to, or for every repository.
    public func diskUsage(forRepoAt dir: URL? = nil) async -> Int64 {
        let folders: [URL]
        if let dir {
            guard let repo = await RepoInfo.load(dir) else { return 0 }
            folders = [storeURL(for: repo.commonDir)]
        } else {
            folders = [root]
        }
        var total: Int64 = 0
        for folder in folders {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileAllocatedSizeKey])
            while let file = files?.nextObject() as? URL {
                total += Int64((try? file.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0)
            }
        }
        return total
    }

    /// Deletes every copy of the repository `dir` belongs to, or of every repository.
    public func deleteAll(forRepoAt dir: URL? = nil) async throws {
        let target: URL
        if let dir {
            guard let repo = await RepoInfo.load(dir) else { return }
            target = storeURL(for: repo.commonDir)
        } else {
            target = root
        }
        try await serialized {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        }
    }

    /// Deletes copies older than `settings.retentionDays`, then the oldest while a store is over `maxStoreSize`.
    public func prune(now: Date = Date()) async {
        let stores = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for store in stores where store.pathExtension == "git" {
            try? await serialized {
                try await Self.$isInternal.withValue(true) { try await self.pruneNow(store, now: now) }
            }
        }
    }

    private func pruneNow(_ store: URL, now: Date = Date()) async throws {
        let storeEnv = env(store)
        let out = try await run(["for-each-ref", "--sort=committerdate", "--format=%(refname) %(committerdate:unix)", "refs/snapshots/"],
                                store: storeEnv)
        var refs: [(name: String, date: Double)] = out.split(separator: "\n").compactMap {
            let parts = $0.split(separator: " ")
            guard parts.count == 2, let date = Double(parts[1]) else { return nil }
            return (String(parts[0]), date)
        }
        let cutoff = now.timeIntervalSince1970 - Double(settings.retentionDays) * 86_400
        var deleted = refs.filter { $0.date < cutoff }.map(\.name)
        refs.removeAll { $0.date < cutoff }
        let repoPath = (try? String(contentsOf: store.appendingPathComponent(Self.repoFile), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let repoExists = !repoPath.isEmpty && FileManager.default.fileExists(atPath: repoPath)

        func delete(_ names: [String]) async throws {
            guard !names.isEmpty else { return }
            _ = try await run(["update-ref", "--stdin"], store: storeEnv, input: names.map { "delete \($0)\n" }.joined())
        }
        try await delete(deleted)
        if refs.isEmpty, !deleted.isEmpty || !repoExists || holdsOnlyPreparedFiles(store, now: now) {
            try? FileManager.default.removeItem(at: store)
            return
        }
        guard repoExists else { return }

        var size = await folderSize(store)
        var rounds = 0
        while size > settings.maxStoreSize, refs.count > 1, rounds < 4 {
            let drop = refs.prefix(max(1, refs.count / 4)).map(\.name)
            refs.removeFirst(drop.count)
            try await delete(drop)
            deleted += drop
            try await consolidate(store, keeping: refs.map(\.name), repo: URL(fileURLWithPath: repoPath))
            size = await folderSize(store)
            rounds += 1
        }
        if !deleted.isEmpty, rounds == 0 {
            try await consolidate(store, keeping: refs.map(\.name), repo: URL(fileURLWithPath: repoPath))
        }
    }

    /// No copy was ever saved, and `prepare` last wrote more than an hour ago: another Cairn may be saving its first copy.
    /// Looks at the files, because `for-each-ref` leaves out a damaged ref and still succeeds.
    private func holdsOnlyPreparedFiles(_ store: URL, now: Date) -> Bool {
        let fm = FileManager.default
        let refs = store.appendingPathComponent("refs/snapshots").path, packed = store.appendingPathComponent("packed-refs").path
        guard let changed = (try? fm.attributesOfItem(atPath: store.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(changed) > 3600 else { return false }
        // Copies in a `reftable` cannot be judged from here.
        guard !fm.fileExists(atPath: store.appendingPathComponent("reftable").path) else { return false }
        return !fm.fileExists(atPath: packed) && (!fm.fileExists(atPath: refs) || (try? fm.contentsOfDirectory(atPath: refs))?.isEmpty == true)
    }

    /// One pack with what the kept copies need and the repository does not keep; the rest is deleted.
    private func consolidate(_ store: URL, keeping tips: [String], repo: URL) async throws {
        let storeEnv = env(store)
        let packDir = store.appendingPathComponent("objects/pack")
        let old = (try? FileManager.default.contentsOfDirectory(at: packDir, includingPropertiesForKeys: nil)) ?? []
        guard !tips.isEmpty else { return }
        let before = Set(old.map(\.lastPathComponent))
        let wrote = try await packUnprotected(tips, repo: repo, excluding: [], store: store)
        let now = (try? FileManager.default.contentsOfDirectory(at: packDir, includingPropertiesForKeys: nil)) ?? []
        // Only once the new pack exists: until then the old ones hold the only copy.
        if wrote, !now.contains(where: { !before.contains($0.lastPathComponent) && $0.pathExtension == "pack" }) { return }
        for file in old { try? FileManager.default.removeItem(at: file) }
        _ = try await run(["prune", "--expire=now"], store: storeEnv)
    }

    private func folderSize(_ url: URL) async -> Int64 {
        var total: Int64 = 0
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileAllocatedSizeKey])
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0)
        }
        return total
    }

    // MARK: - Store

    static let repoFile = "cairn-repository"

    struct Meta: Codable {
        var title: String
        var worktree: String
        var branch: String?
        var head: String?
        var paths: [String]?
        var hasFiles = false
        var refs: [RecoverySnapshot.SavedRef] = []
        var skipped: [RecoverySnapshot.SkippedFile] = []
    }

    struct RepoInfo {
        let commonDir: URL
        let index: URL
        let top: URL
        let head: String?
        let branch: String?

        static func load(_ dir: URL) async -> RepoInfo? {
            guard FileManager.default.fileExists(atPath: dir.path),
                  let out = try? await Git.run(["rev-parse", "--path-format=absolute", "--git-common-dir", "--git-path", "index",
                                                "--show-toplevel"], in: dir) else { return nil }
            let lines = out.split(separator: "\n").map(String.init)
            guard lines.count == 3 else { return nil }
            let head = (try? await Git.run(["rev-parse", "-q", "--verify", "HEAD"], in: dir))?.trimmingCharacters(in: .whitespacesAndNewlines)
            let branch = (try? await Git.run(["symbolic-ref", "-q", "--short", "HEAD"], in: dir))?.trimmingCharacters(in: .whitespacesAndNewlines)
            return RepoInfo(commonDir: URL(fileURLWithPath: lines[0]).standardizedFileURL.resolvingSymlinksInPath(),
                            index: URL(fileURLWithPath: lines[1]), top: URL(fileURLWithPath: lines[2]),
                            head: head?.isEmpty == false ? head : nil, branch: branch?.isEmpty == false ? branch : nil)
        }
    }

    /// One store per repository, shared by its worktrees: they share objects and branches.
    func storeURL(for commonDir: URL) -> URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in commonDir.path.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return root.appendingPathComponent(String(format: "%016llx.git", hash), isDirectory: true)
    }

    private func openStore(for repo: RepoInfo) async throws -> URL {
        let store = storeURL(for: repo.commonDir)
        let fm = FileManager.default
        if !fm.fileExists(atPath: store.appendingPathComponent("HEAD").path) {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            _ = try await Git.run(["init", "--bare", "-q", store.path], in: root)
            for (key, value) in [("gc.auto", "0"), ("core.logAllRefUpdates", "false"), ("core.fsmonitor", "false"),
                                 ("filter.lfs.clean", ""), ("filter.lfs.smudge", ""), ("filter.lfs.process", ""),
                                 ("filter.lfs.required", "false"), ("uploadpack.allowAnySHA1InWant", "true")] {
                _ = try await run(["config", key, value], store: env(store))
            }
        }
        try (repo.commonDir.appendingPathComponent("objects").path + "\n")
            .write(to: store.appendingPathComponent("objects/info/alternates"), atomically: true, encoding: .utf8)
        try repo.commonDir.path.write(to: store.appendingPathComponent(Self.repoFile), atomically: true, encoding: .utf8)
        // The store reads its own `info/exclude`, not the repository's.
        let exclude = store.appendingPathComponent("info/exclude")
        try? fm.removeItem(at: exclude)
        try fm.createDirectory(at: exclude.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: repo.commonDir.appendingPathComponent("info/exclude"), to: exclude)
        return store
    }

    func env(_ store: URL, workTree: URL? = nil, index: URL? = nil) -> [String: String] {
        var env = ["GIT_DIR": store.path, "GIT_AUTHOR_NAME": "Cairn", "GIT_AUTHOR_EMAIL": "cairn@localhost",
                   "GIT_COMMITTER_NAME": "Cairn", "GIT_COMMITTER_EMAIL": "cairn@localhost"]
        if let workTree { env["GIT_WORK_TREE"] = workTree.path }
        if let index { env["GIT_INDEX_FILE"] = index.path }
        return env
    }

    @discardableResult
    private func run(_ args: [String], store env: [String: String], in dir: URL? = nil, input: String? = nil, date: Date? = nil) async throws -> String {
        String(decoding: try await runData(args, store: env, in: dir, input: input, date: date), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runData(_ args: [String], store env: [String: String], in dir: URL? = nil, input: String? = nil, date: Date? = nil) async throws -> Data {
        var env = env
        if let date {
            env["GIT_AUTHOR_DATE"] = "@\(Int64(date.timeIntervalSince1970)) +0000"
            env["GIT_COMMITTER_DATE"] = env["GIT_AUTHOR_DATE"]
        }
        let output = try await Git.runCapture(args, in: dir ?? URL(fileURLWithPath: env["GIT_DIR"] ?? "/"), extraEnv: env, input: input)
        guard output.exitCode == 0 else {
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(message: message.isEmpty ? "git \(args.first ?? "") exited with \(output.exitCode)" : message)
        }
        return output.stdoutData
    }

    /// Store work runs one at a time: two actions at once must not share a store mid-write.
    private func serialized<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = enqueue(work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func enqueue<T: Sendable>(priority: TaskPriority? = nil, _ work: @escaping @Sendable () async throws -> T) -> Task<T, Error> {
        lock.withLock {
            let previous = tail
            let task = Task(priority: priority) { [previous] in
                _ = await previous?.value
                return try await work()
            }
            tail = Task { _ = try? await task.value }
            return task
        }
    }
}
