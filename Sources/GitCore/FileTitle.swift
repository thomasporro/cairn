/// How a file reads in a list or header: its name first, then where it is or what it was called.
public struct FileTitle: Hashable, Sendable {
    public let name: String
    /// The folder, or `← old name` for a renamed file. Empty for a file at the top of the repository.
    public let detail: String
    /// Everything, for tooltips: `old/path → new/path` or the path.
    public let full: String

    public init(path: String, originalPath: String = "") {
        func split(_ path: String) -> (folder: Substring, name: Substring) {
            guard let slash = path.lastIndex(of: "/") else { return ("", path[...]) }
            return (path[..<slash], path[path.index(after: slash)...])
        }
        let new = split(path)
        name = String(new.name)
        guard !originalPath.isEmpty, originalPath != "/dev/null", originalPath != path else {
            detail = String(new.folder)
            full = path
            return
        }
        let old = split(originalPath)
        // Only moved: the old folder says it all. Renamed in place: the old name does.
        detail = "← " + (old.folder == new.folder ? String(old.name) : originalPath)
        full = "\(originalPath) → \(path)"
    }
}
