import Foundation

/// What to confirm before a commit, mirrors the prompts in `WorkingCopy.CommitAsync` (src/ViewModels/WorkingCopy.cs).
public enum CommitWarnings {
    /// `changes` are the files the commit will take.
    public static func messages(isDetachedHead: Bool, changes: [LocalChange], filter: String) -> [String] {
        var result: [String] = []
        if isDetachedHead {
            result.append("You are not on a branch (detached HEAD). The new commit will not belong to any branch.")
        }
        let all = Set(changes.map(\.path)).count
        let hidden = all - Set(SearchFilters.filterLocalChanges(changes, query: filter).map(\.path)).count
        if hidden > 0 {
            result.append("The filter hides \(hidden) of the \(all) \(all == 1 ? "file" : "files") in this commit. Hidden files will be committed too.")
        }
        return result
    }
}
