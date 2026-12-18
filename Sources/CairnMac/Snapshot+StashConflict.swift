import Foundation
import GitCore

/// A checkout with Stash and Reapply whose reapply conflicts, run through the real model.
extension Snapshot {
    static let stashConflictRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-stash")

    static func showStashConflict(_ page: String, model: RepoModel) async {
        let url = stashConflictRepoURL
        do {
            try await seedStashConflictRepo(at: url)
        } catch {
            print("SELF stash conflict: FAIL (seed: \(error))")
            return
        }
        model.openRepository(url)
        model.sidebarSelection = .allBranches
        await model.reload()
        do {
            try await model.withSubmodulesFollowing {
                try await CheckoutCommand.checkoutBranch("feature/accent-picker", localChangesAction: .stashAndReapply, in: url)
            }
        } catch {
            print("SELF stash conflict: FAIL (checkout threw \(error))")
            return
        }
        await model.reload()
        let toast = model.toasts.contains { $0.title == "Local Changes Reapplied with Conflicts" }
        let tracked = model.stashConflict?.sha == model.stashes.first?.sha && model.conflictSideNames == .stash
        print("SELF stash conflict closes the sheet, warns and opens Local Changes: \(toast && tracked && model.sidebarSelection == .localChanges ? "PASS" : "FAIL")")

        guard let change = model.unstaged.first(where: { $0.path == "Theme.swift" && $0.isConflicted }) else {
            print("SELF stash conflict: FAIL (no conflict)")
            return
        }
        switch page {
        case "working-copy-stash-resolved":
            try? "let accent = \"ocean\"\nlet sizes = [10, 12, 14, 18]\n"
                .write(to: url.appendingPathComponent("Theme.swift"), atomically: true, encoding: .utf8)
            await model.stage([change])
            await model.reload()
            // Git can no longer tell; the saved record must.
            let kept = model.stashConflict != nil && !model.hasConflicts
            print("SELF stash conflict is remembered once resolved: \(kept ? "PASS" : "FAIL")")
            model.toasts = []
        case "conflict-editor-stash-sheet":
            model.toasts = []
            model.selectUnstaged([change.id])
            model.activeSheet = .resolveConflicts(change, previewResolutions: [])
        default:
            model.selectUnstaged([change.id])
        }
    }

    /// `main` with a local edit to `Theme.swift` and a staged new file; the branch changes `Theme.swift` too.
    static func seedStashConflictRepo(at url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        func git(_ args: String...) async throws { _ = try await Git.run(args, in: url) }
        func write(_ path: String, _ text: String) throws {
            try text.write(to: url.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try await git("init", "--initial-branch=main")
        try await git("config", "user.name", "Alex Rivera")
        try await git("config", "user.email", "alex@cairn.dev")
        try write("Theme.swift", "let accent = \"default\"\nlet sizes = [11, 13, 15]\n")
        try await git("add", "-A")
        try await git("commit", "-m", "Initial theme")
        try await git("checkout", "-b", "feature/accent-picker")
        try write("Theme.swift", "let accent = \"graphite\"\nlet sizes = [10, 12, 14, 18]\n")
        try await git("commit", "-am", "Switch default accent to graphite")
        try await git("checkout", "main")
        try write("Theme.swift", "let accent = \"ocean\"\nlet sizes = [11, 13, 16]\n")
        try write("Notes.md", "# Accent ideas\n")
        try await git("add", "Notes.md")
    }
}
