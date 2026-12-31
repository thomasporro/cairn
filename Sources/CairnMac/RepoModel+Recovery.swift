import AppKit
import GitCore

/// What Recover Lost Work says, in one place so the sheets, Settings and toasts agree.
enum RecoveryCopy {
    static let beforeRestore = "Before Restore"

    static var maxFileSize: String {
        ByteCountFormatter.string(fromByteCount: RecoveryStore.shared.settings.maxFileSize, countStyle: .binary)
    }

    static var coverage: String {
        "Cairn saves a copy before you discard changes, reset --hard, delete untracked files, switch branch discarding changes, "
            + "abort a merge or rebase, delete a branch or stash, force push or remove a worktree. "
            + "Not saved: gitignored files, files over \(maxFileSize), what is inside submodules, and anything done outside Cairn "
            + "(your editor, Terminal, other Git apps). Copies stay on this Mac."
    }

    /// Measured on t3code (40k files): ~1 s for a few changes, ~3 s for 3,000 (docs/performance-runtime.md).
    static let cost = "Saving a copy makes these actions slower: about a second on a large repository, "
        + "a few seconds with thousands of changed files."

    /// Under a sheet that removes work.
    static func keptNote(days: Int, what: String = "your changes") -> String {
        "Cairn keeps a copy of \(what) for \(days) \(days == 1 ? "day" : "days") in Recover Lost Work (⌥⌘Z). "
            + "Gitignored files and files over \(maxFileSize) are not saved."
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
    }
}

extension RepoModel {
    func requestRecoverLostWork(selecting id: String? = nil) {
        guard url != nil else { return }
        activeSheet = .recoverLostWork(selected: id)
    }

    /// Says a copy was saved, with Undo when only files were lost.
    func recoverySnapshotSaved(_ snapshot: RecoverySnapshot) {
        guard url != nil, snapshot.title != RecoveryCopy.beforeRestore else { return }
        let days = RecoveryStore.shared.settings.retentionDays
        var message = "\(snapshot.title). You can get it back for \(days) \(days == 1 ? "day" : "days") in Recover Lost Work."
        if !snapshot.skipped.isEmpty {
            let names = snapshot.skipped.prefix(3).map { "\(($0.path as NSString).lastPathComponent) (\(RecoveryCopy.size($0.size)))" }
            message += " Not saved, over \(RecoveryCopy.maxFileSize): \(names.joined(separator: ", "))"
                + (snapshot.skipped.count > 3 ? " and \(snapshot.skipped.count - 3) more." : ".")
        }
        let filesOnly = snapshot.hasFiles && snapshot.refs.isEmpty
        showToast(AppToast(kind: snapshot.skipped.isEmpty ? .info : .warning, title: "Copy Saved", message: message,
                           action: filesOnly ? .undo(snapshotID: snapshot.id) : .recover(snapshotID: snapshot.id)))
    }

    func performToastAction(_ action: ToastAction) {
        switch action {
        case .recover(let id): requestRecoverLostWork(selecting: id)
        case .undo(let id): Task { await undoRecovery(id) }
        case .createPullRequest(let page, _, let ref):
            if let branch = branches.first(where: { $0.ref == ref }) { createPullRequest(from: branch) } else { openInBrowser(page) }
        case .copyLink(let url): copyToPasteboard(url.absoluteString)
        case .pullBranch(let name, _): pullAfterMerge(name)
        case .deleteLocalBranch(let name, let sha): Task { await deleteMergedBranch(name, sha: sha) }
        case .editAccount: break // Opens Settings, which the launcher does.
        }
    }

    /// Puts back every file of a copy.
    func undoRecovery(_ id: String) async {
        guard let url else { return }
        let store = RecoveryStore.shared
        guard let snapshot = await store.snapshots(forRepoAt: url).first(where: { $0.id == id }) else { return }
        let files = await store.files(of: snapshot, forRepoAt: url)
        await restoreRecovery(files.map(\.path), from: snapshot)
    }

    /// The worktree a copy came from, or this one when it was removed.
    func recoveryTarget(for snapshot: RecoverySnapshot) -> URL? {
        FileManager.default.fileExists(atPath: snapshot.worktree) ? URL(fileURLWithPath: snapshot.worktree) : url
    }

    func restoreRecovery(_ paths: [String], from snapshot: RecoverySnapshot, staged: Bool = false) async {
        guard let target = recoveryTarget(for: snapshot), !paths.isEmpty else { return }
        do {
            try await withWatcherSuspended {
                try await RecoveryStore.shared.restore(paths, from: snapshot, staged: staged, into: target)
            }
            await loadLocalChanges()
            showToast(AppToast(kind: .info, title: paths.count == 1 ? "File Restored" : "\(paths.count) Files Restored",
                               message: paths.count == 1 ? paths[0] : "Into \((target.path as NSString).abbreviatingWithTildeInPath)."))
        } catch {
            showToast(AppToast(title: "Couldn't Restore", message: "\(error)"))
        }
    }

    func restoreRecoveredRef(_ ref: RecoverySnapshot.SavedRef) async {
        guard let url else { return }
        do {
            try await RecoveryStore.shared.restore(ref, as: ref.restoreAs, in: url)
            await reload()
            showToast(AppToast(kind: .info, title: ref.restoreAs.isEmpty ? "Stash Restored" : "Branch Created",
                               message: ref.restoreAs.isEmpty ? (ref.subject ?? "On the stash list.") : ref.restoreAs))
        } catch {
            showToast(AppToast(title: ref.restoreAs.isEmpty ? "Couldn't Restore Stash" : "Couldn't Create Branch", message: "\(error)"))
        }
    }

    /// Save As for one saved file.
    func saveRecoveredFile(_ path: String, from snapshot: RecoverySnapshot) async {
        guard let url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try await RecoveryStore.shared.contents(of: path, in: snapshot, forRepoAt: url).write(to: destination)
        } catch {
            showToast(AppToast(title: "Couldn't Save File", message: "\(error)"))
        }
    }
}
