import CoreServices
import Foundation

public struct RepoWatchEvent: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let workingCopy = RepoWatchEvent(rawValue: 1 << 0)
    public static let refs = RepoWatchEvent(rawValue: 1 << 1)

    /// How long to wait before showing these changes; nil waits until the repository is on screen.
    /// Behind another tab or another app nobody works in it, and `git status` is slow on a large repository.
    public func refreshDelay(isOnScreen: Bool, isAppActive: Bool) -> Duration? {
        if isEmpty { return nil }
        if isOnScreen && isAppActive { return .zero }
        // Behind another tab only the number of changes shows.
        return isOnScreen || contains(.workingCopy) ? .seconds(10) : nil
    }
}

/// FSEvents-based repository file watcher, mirroring src/Models/Watcher.cs.
public final class RepoWatcher: @unchecked Sendable {
    /// Watched folders with the prefix that turns their files into `classify` paths.
    /// A linked worktree or submodule keeps its git dir outside the working folder.
    private let roots: [(path: String, prefix: String, sharedOnly: Bool)]
    private static let queueKey = DispatchSpecificKey<ObjectIdentifier>()
    private let queue = DispatchQueue(label: "it.thomasporro.cairn.repowatcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable (RepoWatchEvent) -> Void

    private var stream: FSEventStreamRef?
    private var pendingEvents: RepoWatchEvent = []
    private var debounceWorkItem: DispatchWorkItem?
    private var firstPending: Date?
    private var lockCount = 0
    private var stopped = false

    public init(
        repoURL: URL,
        debounceInterval: TimeInterval = 0.3,
        onChange: @escaping @Sendable (RepoWatchEvent) -> Void
    ) {
        let root = Self.realPath(repoURL)
        var roots = [(path: root, prefix: "", sharedOnly: false)]
        func addOutside(_ dir: URL, sharedOnly: Bool) {
            let path = Self.realPath(dir)
            guard !roots.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) else { return }
            roots.append((path, ".git/", sharedOnly))
        }
        addOutside(InProgressCommand.resolveGitDir(in: repoURL), sharedOnly: false)
        addOutside(InProgressCommand.resolveCommonDir(in: repoURL), sharedOnly: true)
        // Longest first: a worktree's git dir sits inside the shared one.
        self.roots = roots.sorted { $0.path.count > $1.path.count }
        self.debounceInterval = debounceInterval
        self.onChange = onChange
        queue.setSpecific(key: Self.queueKey, value: ObjectIdentifier(self))
    }

    /// FSEvents reports real paths (`/private/var`, not `/var`).
    private static func realPath(_ url: URL) -> String {
        guard let real = realpath(url.path, nil) else { return url.standardizedFileURL.path }
        defer { free(real) }
        return String(cString: real)
    }

    deinit {
        stop()
    }

    public func start() {
        queue.sync {
            guard !stopped, stream == nil else { return }

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let paths = roots.map(\.path) as CFArray
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagNoDefer
            )

            let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
                guard let info else { return }
                let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
                let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
                // After an overflow the paths are only a folder to rescan, so refresh everything.
                let overflow = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
                let dropped = (0..<numEvents).contains { eventFlags[$0] & overflow != 0 }
                watcher.handle(dropped ? [.refs, .workingCopy] : watcher.events(for: paths))
            }

            guard let s = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                paths,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.2,
                flags
            ) else {
                return
            }

            FSEventStreamSetDispatchQueue(s, queue)
            FSEventStreamStart(s)
            stream = s
        }
    }

    public func stop() {
        // `deinit` can run on our own queue, where `sync` would deadlock.
        if DispatchQueue.getSpecific(key: Self.queueKey) == ObjectIdentifier(self) {
            tearDown()
        } else {
            queue.sync { tearDown() }
        }
    }

    private func tearDown() {
        stopped = true
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let s = stream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            stream = nil
        }
    }

    public func suspend() {
        queue.sync { lockCount += 1 }
    }

    public func resume() {
        queue.sync { lockCount = max(0, lockCount - 1) }
    }

    /// Classifies a repo-relative path into which parts of repo state changed.
    public static func classify(relativePath: String) -> RepoWatchEvent {
        let name = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if name.isEmpty || name == ".git" || name.hasSuffix("/.git") {
            return []
        }

        if name.hasPrefix(".git/") {
            let gitSub = String(name.dropFirst(5))
            if gitSub.contains("fsmonitor--daemon/") || gitSub.hasSuffix(".lock") || gitSub.hasPrefix("lfs/") {
                return []
            }
            if gitSub == "HEAD" ||
                gitSub == "BISECT_START" ||
                gitSub == "packed-refs" ||
                gitSub.hasPrefix("refs/heads/") ||
                gitSub.hasPrefix("refs/remotes/") ||
                gitSub.hasPrefix("refs/tags/") ||
                gitSub == "refs/stash" ||
                gitSub == "logs/refs/stash" ||
                (gitSub.hasPrefix("worktrees/") && gitSub.hasSuffix("/HEAD")) ||
                gitSub.hasPrefix("reftable/") {
                return [.refs, .workingCopy]
            }
            if gitSub == "index" || gitSub.hasPrefix("objects/") || gitSub == "MERGE_HEAD" || gitSub == "REBASE_HEAD" ||
                (gitSub.hasPrefix("modules/") && (gitSub.hasSuffix("/HEAD") || gitSub.hasSuffix("/ORIG_HEAD"))) {
                return [.workingCopy]
            }
            return []
        }

        return [.workingCopy]
    }

    private func events(for paths: [String]) -> RepoWatchEvent {
        paths.reduce(into: []) { events, path in
            guard let root = roots.first(where: { path.hasPrefix($0.path + "/") }) else { return }
            let sub = path.dropFirst(root.path.count + 1)
            if root.sharedOnly, !sub.hasPrefix("refs/"), !sub.hasPrefix("reftable/"), sub != "packed-refs",
               sub != "logs/refs/stash" { return }
            events.formUnion(Self.classify(relativePath: root.prefix + sub))
        }
    }

    private func handle(_ events: RepoWatchEvent) {
        guard !stopped, lockCount == 0, !events.isEmpty else { return }
        pendingEvents.formUnion(events)

        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, self.lockCount == 0 else { return }
            let toFire = self.pendingEvents
            self.pendingEvents = []
            self.firstPending = nil
            guard !toFire.isEmpty else { return }
            self.onChange(toFire)
        }
        debounceWorkItem = workItem
        // A build that writes all the time would push the refresh back forever; fire after 2 s at most.
        let waited = -(firstPending ?? Date()).timeIntervalSinceNow
        firstPending = firstPending ?? Date()
        queue.asyncAfter(deadline: .now() + max(0, min(debounceInterval, 2 - waited)), execute: workItem)
    }
}
