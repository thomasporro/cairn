import Foundation

/// A copy of Cairn's own settings files, made before nightly builds start to write them.
public enum SettingsBackup {
    /// Copies the JSON files in `folder` to a new folder in `folder/Backups`, and returns it.
    /// Leaves out Snapshots, the copies of Recover Lost Work: they can be large.
    @discardableResult
    public static func make(
        of folder: URL = RecentRepositoryStore.defaultFileURL.deletingLastPathComponent(), at date: Date = .now
    ) throws -> URL {
        let files = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let backup = folder.appending(path: "Backups/\(formatter.string(from: date))", directoryHint: .isDirectory)
        try files.createDirectory(at: backup, withIntermediateDirectories: true)
        for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where file.pathExtension == "json" {
            try files.copyItem(at: file, to: backup.appending(path: file.lastPathComponent))
        }
        return backup
    }
}
