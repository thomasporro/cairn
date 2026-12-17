import AppKit
import GitCore
import SwiftUI

/// Self-checks of milestone M9, run by `Snapshot` on throwaway repositories.
@MainActor
enum SnapshotChecks {
    /// A repository of its own with one commit, and a model that shares nothing with the tabs.
    static func probe(_ name: String) async throws -> (model: RepoModel, url: URL) {
        let url = URL(fileURLWithPath: "/tmp/Cairn-seed-\(name)")
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        _ = try await Git.run(["init", "--initial-branch=main"], in: url)
        _ = try await Git.run(["config", "user.name", "Alex Rivera"], in: url)
        _ = try await Git.run(["config", "user.email", "alex@cairn.dev"], in: url)
        _ = try await Git.run(["config", "commit.gpgsign", "false"], in: url)
        try write("one\n", to: "a.txt", in: url)
        _ = try await Git.run(["add", "-A"], in: url)
        _ = try await Git.run(["commit", "-m", "First"], in: url)
        let stores = url.appendingPathComponent(".git/cairn-test")
        try FileManager.default.createDirectory(at: stores, withIntermediateDirectories: true)
        let model = RepoModel(
            recentStore: RecentRepositoryStore(fileURL: stores.appendingPathComponent("recent.json")),
            uiStateStore: RepoUIStateStore(fileURL: stores.appendingPathComponent("ui.json"))
        )
        model.openRepository(url)
        await model.reload()
        return (model, url)
    }

    static func write(_ text: String, to path: String, in repo: URL) throws {
        try text.write(to: repo.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    static func report(_ name: String, _ failure: String?) {
        print("SELF \(name): \(failure.map { "FAIL \($0)" } ?? "PASS")")
    }

    /// Commit, Commit with Auto-Stage, and Commit and Push all sign off and skip a failing hook.
    static func checkCommitOptions() async {
        let name = "commit options apply to every way to commit"
        do {
            let (model, url) = try await probe("commit-options")
            defer { model.closeRepository() }
            let hook = url.appendingPathComponent(".git/hooks/pre-commit")
            try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)

            func attempt(_ message: String, _ commit: () async -> Void) async throws -> Bool {
                try write("\(message)\n", to: "a.txt", in: url)
                await model.loadLocalChanges()
                await model.stageAll()
                model.commitMessage = message
                await commit()
                let head = try await CommitCommand.loadFullMessage(in: url)
                return head.hasPrefix(message) && head.contains("Signed-off-by: Alex Rivera <alex@cairn.dev>")
            }
            model.setCommitOption(\.signsOffCommits, true)
            if try await attempt("Hooked", { await model.requestCommit() }) || model.localChangesError == nil {
                return report(name, "the hook did not stop a normal commit")
            }
            model.setCommitOption(\.skipsCommitHooks, true)
            let plain = try await attempt("Plain") { await model.requestCommit() }
            let staged = try await attempt("Auto") { await model.commitFromShortcut(autoStage: true, push: false) }
            let pushed = try await attempt("Push") { await model.commitFromShortcut(autoStage: false, push: true) }
            let saved = RepoModel.loadUIState(from: model.uiStateStore, path: url.path)
            let kept = saved.signsOffCommits && saved.skipsCommitHooks
            report(name, plain && staged && pushed && kept ? nil : "\(plain) \(staged) \(pushed) \(kept) \(model.localChangesError ?? "")")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Local changes in the way: git refuses, the stash stays, and the error reaches the sheet.
    static func checkBranchFromStash() async {
        let name = "a refused branch from a stash keeps the stash"
        do {
            let (model, url) = try await probe("stash-branch")
            defer { model.closeRepository() }
            try write("stashed\n", to: "a.txt", in: url)
            try await StashCommand.push(message: "Work", includeUntracked: true, onlyStaged: false, afterMode: .discard, in: url)
            try write("two\n", to: "a.txt", in: url)
            _ = try await Git.run(["commit", "-am", "Second"], in: url)
            try write("in the way\n", to: "a.txt", in: url)
            await model.reload()
            guard let stash = model.stashes.first else { return report(name, "no stash") }
            var message: String?
            do { try await model.createBranch(named: "rescue", from: stash) } catch { message = "\(error)" }
            let kept = model.stashes.first?.id == stash.id && model.currentBranch?.name == "main"
            _ = try await Git.run(["checkout", "--", "a.txt"], in: url)
            try await model.createBranch(named: "rescue", from: stash)
            let moved = model.stashes.isEmpty && model.currentBranch?.name == "rescue" && model.unstaged.map(\.path) == ["a.txt"]
            report(name, kept && moved && message?.contains("a.txt") == true ? nil : "\(kept) \(moved) \(message ?? "no error")")
        } catch {
            report(name, "\(error)")
        }
    }

    /// Commits pointer files as they are, so it works without git-lfs.
    static func prepareLFSRepo() async throws -> URL {
        let (model, url) = try await probe("lfs")
        model.closeRepository()
        func pointer(_ digit: Character, _ size: Int) -> String {
            "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "4d7a21\(digit)", count: 9))\(digit)\nsize \(size)\n"
        }
        for (text, message) in [(pointer("a", 1_482_113), "Add intro video"), (pointer("b", 2_910_447), "Re-export intro video")] {
            try write(text, to: "intro.mov", in: url)
            _ = try await Git.run(["add", "-A"], in: url)
            _ = try await Git.run(["commit", "-m", message], in: url)
        }
        return url
    }

    /// 1,000 lines with a change every 40 lines.
    static func prepareLongFileRepo() async throws -> URL {
        let (model, url) = try await probe("long-file")
        model.closeRepository()
        var lines = (1...1000).map { "let row\($0) = \($0 * 7)" }
        try write(lines.joined(separator: "\n") + "\n", to: "Rows.swift", in: url)
        _ = try await Git.run(["add", "-A"], in: url)
        _ = try await Git.run(["commit", "-m", "Add rows"], in: url)
        for i in stride(from: 39, to: 1000, by: 40) { lines[i] = "let row\(i + 1) = 0 // reset" }
        try write(lines.joined(separator: "\n") + "\n", to: "Rows.swift", in: url)
        return url
    }

    /// The first change on screen stays at its height when more, fewer or all lines are shown.
    static func checkDiffPlace(model: RepoModel, name: String) async {
        func settle() async { try? await Task.sleep(for: .seconds(0.6)) }
        func place() -> (line: Int, height: Int)? {
            guard let viewport = DiffViewport.latest, let visible = viewport.visibleRows,
                  let row = visible.first(where: { viewport.rows.indices.contains($0) && viewport.rows[$0].isChange })
            else { return nil }
            return (max(viewport.rows[row].old, viewport.rows[row].new), row - visible.lowerBound)
        }
        for _ in 1...5 {
            model.requestStepHunk(delta: 1)
            await settle()
        }
        var seen = [place()]
        let steps: [() -> Void] = [
            { AppSettings.shared.value.showsAllDiffLines = false },
            { model.requestDiffLines(more: true) },
            { model.requestDiffLines(more: true) },
            { model.requestDiffLines(more: false) },
            { AppSettings.shared.value.showsAllDiffLines = true },
        ]
        for step in steps {
            step()
            await settle()
            seen.append(place())
        }
        let lines = Set(seen.map { $0?.line ?? 0 }), heights = seen.map { $0?.height ?? -99 }
        let ok = lines.count == 1 && lines.first! > 200 && heights.max()! - heights.min()! <= 1
        report("\(name) keeps its place", ok ? nil : "\(seen)")
    }
}
