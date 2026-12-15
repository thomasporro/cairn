import CoreServices
import Foundation

public struct RepoWatchEvent: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let workingCopy = RepoWatchEvent(rawValue: 1 << 0)
    public static let refs = RepoWatchEvent(rawValue: 1 << 1)
}

/// FSEvents-based repository file watcher, mirroring src/Models/Watcher.cs.
public final class RepoWatcher: @unchecked Sendable {
    private let rootPath: String
    private let queue = DispatchQueue(label: "it.thomasporro.cairn.repowatcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable (RepoWatchEvent) -> Void

    private var stream: FSEventStreamRef?
    private var pendingEvents: RepoWatchEvent = []
    private var debounceWorkItem: DispatchWorkItem?
    private var lockCount = 0
    private var stopped = false

    public init(
        repoURL: URL,
        debounceInterval: TimeInterval = 0.3,
        onChange: @escaping @Sendable (RepoWatchEvent) -> Void
    ) {
        let resolved = repoURL.resolvingSymlinksInPath().standardizedFileURL.path
        self.rootPath = resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
        self.debounceInterval = debounceInterval
        self.onChange = onChange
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

            let paths = [rootPath] as CFArray
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagNoDefer
            )

            let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
                let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
                watcher.handlePaths(Array(paths.prefix(numEvents)))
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
        queue.sync {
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
                gitSub.hasPrefix("reftable/") {
                return [.refs, .workingCopy]
            }
            if gitSub == "index" || gitSub.hasPrefix("objects/") || gitSub == "MERGE_HEAD" || gitSub == "REBASE_HEAD" {
                return [.workingCopy]
            }
            return []
        }

        return [.workingCopy]
    }

    private func handlePaths(_ paths: [String]) {
        guard !stopped, lockCount == 0 else { return }

        var events: RepoWatchEvent = []
        for fullPath in paths {
            let rel: String
            if fullPath == rootPath {
                continue
            } else if fullPath.hasPrefix(rootPath + "/") {
                rel = String(fullPath.dropFirst(rootPath.count + 1))
            } else {
                // Path may use a symlinked prefix (e.g. /var vs /private/var); compare resolved.
                let resolved = URL(fileURLWithPath: fullPath).resolvingSymlinksInPath().path
                if resolved.hasPrefix(rootPath + "/") {
                    rel = String(resolved.dropFirst(rootPath.count + 1))
                } else {
                    continue
                }
            }
            events.formUnion(Self.classify(relativePath: rel))
        }

        guard !events.isEmpty else { return }
        pendingEvents.formUnion(events)

        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped, self.lockCount == 0 else { return }
            let toFire = self.pendingEvents
            self.pendingEvents = []
            guard !toFire.isEmpty else { return }
            self.onChange(toFire)
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }
}
