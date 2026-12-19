import Foundation

/// Where one side of an image diff comes from.
public enum ImageSource: Equatable, Sendable {
    case none
    /// `git show <spec>`, e.g. `HEAD:icon.png` or `:icon.png` (index).
    case blob(String)
    /// A file in the working tree, relative to the repository.
    case workTree(String)
}

/// Old and new images for a diff target (C# `ViewModels/ImageSource.cs`).
public enum ImageDiff {
    private static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "ico", "icns", "webp", "heic"]

    public static func isImage(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    public static func sources(for target: DiffTarget) -> (old: ImageSource, new: ImageSource) {
        let oldPath = target.originalPath.isEmpty ? target.path : target.originalPath
        switch target {
        case .local(let change, let isStaged):
            if isStaged {
                return (change.index == .added ? .none : .blob("\(change.amendParent ?? "HEAD"):\(oldPath)"),
                        change.index == .deleted ? .none : .blob(":\(change.path)"))
            }
            let isNew = change.workTree == .untracked || change.workTree == .added
            return (isNew ? .none : .blob(":\(oldPath)"),
                    change.workTree == .deleted ? .none : .workTree(change.path))

        case .commit(let commit, let file):
            let old: ImageSource = file.status == "A" ? .none : commit.parents.first.map { .blob("\($0):\(oldPath)") } ?? .none
            return (old, file.status == "D" ? .none : .blob("\(commit.sha):\(file.path)"))

        case .revisions(let base, let target, let file), .fileVersions(let base, let target, let file):
            // Empty revision = working tree (see CompareRevisions).
            func side(_ rev: String, _ path: String) -> ImageSource { rev.isEmpty ? .workTree(path) : .blob("\(rev):\(path)") }
            return (file.status == "A" ? .none : side(base, oldPath), file.status == "D" ? .none : side(target, file.path))

        case .recovery:
            // shortcut: the saved image lives in the store, which `load` cannot read; shown as text diff sizes only.
            return (.none, .none)
        }
    }

    public static func load(_ source: ImageSource, in repo: URL) async -> Data? {
        switch source {
        case .none:
            return nil
        case .workTree(let path):
            return try? Data(contentsOf: repo.appendingPathComponent(path))
        case .blob(let spec):
            let out = try? await Git.runCapture(["cat-file", "blob", spec], in: repo)
            return out?.exitCode == 0 ? out?.stdoutData : nil
        }
    }
}
