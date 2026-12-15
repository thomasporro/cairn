import Foundation

/// Materializes historical git blob bytes into a temporary cache directory while preserving
/// each file's original filename and extension so Quick Look selects the right previewer.
public struct QuickLookCache: Sendable {
    public static let shared = QuickLookCache(
        baseDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("SourceGit-QuickLook-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    )

    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory.standardizedFileURL
    }

    /// Writes `data` for `revision:path` into a deterministic cache path preserving the basename and extension.
    public func materialize(revision: String, path: String, data: Data) throws -> URL {
        let fm = FileManager.default
        let bucket = Self.stableBucket(revision: revision, path: path)
        let folder = baseDirectory.appendingPathComponent(bucket, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let rawName = (path as NSString).lastPathComponent
        let fileName = rawName.isEmpty || rawName == "." || rawName == ".." ? "file" : rawName
        let fileURL = folder.appendingPathComponent(fileName)
        try data.write(to: fileURL, options: .atomic)
        return fileURL.standardizedFileURL
    }

    /// Fetches blob bytes for `revision:path` from `repo` and writes them to the temp cache.
    public func materialize(revision: String, path: String, in repo: URL) async throws -> URL {
        let bytes = try await RevisionFiles.data(revision: revision, path: path, in: repo)
        return try materialize(revision: revision, path: path, data: bytes)
    }

    /// Removes all temporary files materialized by this cache.
    public func cleanup() {
        try? FileManager.default.removeItem(at: baseDirectory)
    }

    /// 64-bit FNV-1a hex digest so paths with the same basename in different folders or revisions never collide.
    private static func stableBucket(revision: String, path: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in revision.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        hash ^= 0
        hash &*= 1_099_511_628_211
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }
}
