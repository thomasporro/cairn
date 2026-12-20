import Foundation

/// One finished git process (C# `Models/CommandLog.cs`).
public struct CommandLogEntry: Identifiable, Sendable {
    public let id: Int
    public let args: [String]
    public let directory: String
    public let start: Date
    public let duration: TimeInterval
    public let exitCode: Int32
    /// stderr, or the start of stdout when stderr is empty; capped at `CommandLog.outputLimit`.
    public let output: String
    /// Run by Recover Lost Work while it saves or reads a copy, not by the user.
    public var isRecovery = false

    public var commandLine: String {
        (["git"] + args.map { $0.contains(where: \.isWhitespace) || $0.isEmpty ? "\"\($0)\"" : $0 }).joined(separator: " ")
    }
}

/// Every git process the app runs, newest last, kept in memory only.
public final class CommandLog: @unchecked Sendable {
    public static let shared = CommandLog()
    public static let outputLimit = 8 * 1024

    private let lock = NSLock()
    private var items: [CommandLogEntry] = []
    private var nextID = 0
    private var listener: (@Sendable (CommandLogEntry) -> Void)?
    public let limit: Int

    public init(limit: Int = 1000) { self.limit = limit }

    /// Called on a background queue after each entry is added.
    public func setListener(_ listener: (@Sendable (CommandLogEntry) -> Void)?) {
        lock.lock(); defer { lock.unlock() }
        self.listener = listener
    }

    @discardableResult
    public func record(args: [String], directory: URL, start: Date, exitCode: Int32, stdout: String, stderr: String,
                       isRecovery: Bool = false) -> CommandLogEntry {
        let raw = stderr.allSatisfy(\.isWhitespace) ? stdout : stderr
        // `prefix` stops at the limit; counting every character of a 20 MB diff takes 14 ms.
        let head = raw.prefix(Self.outputLimit)
        let output = head.endIndex < raw.endIndex ? head + "\n…" : raw
        lock.lock()
        let entry = CommandLogEntry(id: nextID, args: args, directory: directory.path, start: start,
                                    duration: Date().timeIntervalSince(start), exitCode: exitCode, output: output,
                                    isRecovery: isRecovery)
        nextID += 1
        items.append(entry)
        if items.count > limit { items.removeFirst(items.count - limit) }
        let listener = self.listener
        lock.unlock()
        listener?(entry)
        return entry
    }

    public func entries() -> [CommandLogEntry] {
        lock.lock(); defer { lock.unlock() }
        return items
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        items.removeAll()
    }
}
