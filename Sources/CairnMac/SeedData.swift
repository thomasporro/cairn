import AppKit
import Foundation
import GitCore

/// Builds a disposable git repository + bare remote in /tmp for snapshot mode (APP_SEED=1).
/// Never touches the user's real repositories or Application Support store.
enum SeedData {
    static let rootRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-repo")
    static let remoteURL = URL(fileURLWithPath: "/tmp/Cairn-seed-remote.git")
    static let secondRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-docs")
    static let conflictRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-conflict")
    /// Three places that the two branches of the conflict repository change differently.
    private static func themeFile(accent: String, sizes: String, scales: String) -> String {
        """
        import SwiftUI

        /// Colors and type of the app, picked in Settings.
        struct Theme {
            let accent = "\(accent)"
            let cornerRadius: CGFloat = 8
            let spacing: CGFloat = 12

            /// Point sizes, from caption to title.
            let sizes: [CGFloat] = \(sizes)

            enum Density { case compact, regular, large }

            func scale(for density: Density) -> CGFloat {
                switch density {\(scales)
                default: 1
                }
            }
        }

        """
    }
    static let imageRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-images")

    /// A repo whose last commit changes `logo.png` (square → wider circle), for the image-diff snapshots.
    static func prepareImageRepo() async {
        let fm = FileManager.default
        try? fm.removeItem(at: imageRepoURL)
        try? fm.createDirectory(at: imageRepoURL, withIntermediateDirectories: true)
        let repo = imageRepoURL
        func png(width: CGFloat, height: CGFloat, color: NSColor, circle: Bool) -> Data {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            color.setFill()
            let rect = NSRect(x: 0, y: 0, width: width, height: height)
            (circle ? NSBezierPath(ovalIn: rect.insetBy(dx: 8, dy: 8)) : NSBezierPath(rect: rect)).fill()
            NSGraphicsContext.restoreGraphicsState()
            return rep.representation(using: .png, properties: [:]) ?? Data()
        }
        do {
            _ = try await Git.run(["init", "-b", "main"], in: repo)
            _ = try await Git.run(["config", "user.name", "Alex Rivera"], in: repo)
            _ = try await Git.run(["config", "user.email", "alex@example.com"], in: repo)
            try png(width: 160, height: 160, color: .systemOrange, circle: false).write(to: repo.appendingPathComponent("logo.png"))
            _ = try await Git.run(["add", "-A"], in: repo)
            _ = try await Git.run(["commit", "-m", "Add logo"], in: repo)
            try png(width: 240, height: 160, color: .systemTeal, circle: true).write(to: repo.appendingPathComponent("logo.png"))
            _ = try await Git.run(["commit", "-am", "Redraw logo"], in: repo)
        } catch {
            print("SEED image repo failed: \(error)")
        }
    }
    static let missingRepoPath = "/tmp/Cairn-archived-project"

    static let submoduleRepoURL = URL(fileURLWithPath: "/tmp/Cairn-seed-submodules")

    /// A repo with three submodules: clean, modified, and not initialized.
    static func prepareSubmoduleRepo() async {
        let fm = FileManager.default
        let root = submoduleRepoURL
        try? fm.removeItem(at: root)
        if !fm.fileExists(atPath: imageRepoURL.path) { await prepareImageRepo() }
        let id = ["-c", "user.name=Alex Rivera", "-c", "user.email=alex@cairn.dev"]
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try await InitCommand.initialize(at: root)
            try "# App with submodules\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: root)
            _ = try await Git.run(id + ["commit", "-m", "Initial commit"], in: root)
            for (source, path) in [(rootRepoURL, "vendor/app"), (imageRepoURL, "vendor/images"), (conflictRepoURL, "vendor/merge-demo")] {
                _ = try await Git.run(Submodules.addArgs(url: source.path, path: path), in: root)
            }
            _ = try await Git.run(id + ["commit", "-m", "Add submodules"], in: root)
            try "draft\n".write(to: root.appendingPathComponent("vendor/app/DRAFT.md"), atomically: true, encoding: .utf8)
            _ = try await Git.run(Submodules.deinitArgs(path: "vendor/merge-demo"), in: root)
            // A linked worktree on its own branch, made with the app's own command.
            let worktree = root.deletingLastPathComponent().appendingPathComponent("Cairn-seed-submodules-login")
            try? fm.removeItem(at: worktree)
            _ = try await Git.run(Worktrees.addArgs(path: worktree.path, newBranch: "feature/login"), in: root)
        } catch {
            print("SEED submodule repo failed: \(error)")
        }
    }

    static func prepareIfRequested() async -> URL? {
        let env = ProcessInfo.processInfo.environment
        guard env["APP_SEED"] == "1", let storePath = env["APP_STORE"], !storePath.isEmpty else {
            return nil
        }

        let fm = FileManager.default
        for url in [rootRepoURL, remoteURL, secondRepoURL, conflictRepoURL] {
            try? fm.removeItem(at: url)
        }

        do {
            try fm.createDirectory(at: remoteURL, withIntermediateDirectories: true)
            _ = try await Git.run(["init", "--bare", "--initial-branch=main"], in: remoteURL)

            try fm.createDirectory(at: rootRepoURL, withIntermediateDirectories: true)
            _ = try await Git.run(["init", "--initial-branch=main"], in: rootRepoURL)
            _ = try await Git.run(["config", "user.name", "Alex Rivera"], in: rootRepoURL)
            _ = try await Git.run(["config", "user.email", "alex@cairn.dev"], in: rootRepoURL)
            _ = try await Git.run(["remote", "add", "origin", remoteURL.path], in: rootRepoURL)

            try fm.createDirectory(at: rootRepoURL.appendingPathComponent("Sources"), withIntermediateDirectories: true)
            try fm.createDirectory(at: rootRepoURL.appendingPathComponent("Assets"), withIntermediateDirectories: true)

            let readmeV1 = """
            # Cairn Demo

            Native macOS git client written in SwiftUI.

            ## Features
            - Fast commit history
            - Local changes staging
            """
            try readmeV1.write(to: rootRepoURL.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

            let appV1 = """
            import Foundation

            struct AppConfig {
                let name = "Cairn"
                let maxCommits = 200
                let showWhitespace = true

                func summary() -> String {
                    "\\(name) (\\(maxCommits) commits)"
                }
            }
            """
            try appV1.write(to: rootRepoURL.appendingPathComponent("Sources/AppConfig.swift"), atomically: true, encoding: .utf8)

            let binV1 = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x03])
            try binV1.write(to: rootRepoURL.appendingPathComponent("Assets/icon.bin"))

            _ = try await Git.run(["add", "-A"], in: rootRepoURL)
            _ = try await Git.run(["commit", "-m", "Initial scaffold for Cairn Demo"], in: rootRepoURL)

            let appV2 = """
            import Foundation

            struct AppConfig {
                let name = "Cairn"
                let maxCommits = 500
                let showWhitespace = true
                let enableWatcher = true

                func summary() -> String {
                    "\\(name) (\\(maxCommits) commits, watcher=\\(enableWatcher))"
                }
            }
            """
            try appV2.write(to: rootRepoURL.appendingPathComponent("Sources/AppConfig.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: rootRepoURL)
            _ = try await Git.run(["commit", "-m", "Add repository watcher and increase commit limit"], in: rootRepoURL)
            _ = try await Git.run(["push", "-u", "origin", "main"], in: rootRepoURL)

            // Feature branch with a commit merged back into main so History shows colored graph lanes + merge dot
            _ = try await Git.run(["checkout", "-b", "feature/design-tokens"], in: rootRepoURL)
            let tokensV1 = "enum Space { static let sm = 8 }\n"
            try tokensV1.write(to: rootRepoURL.appendingPathComponent("Sources/Tokens.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: rootRepoURL)
            _ = try await Git.run(["commit", "-m", "Add spacing scale tokens"], in: rootRepoURL)
            _ = try await Git.run(["push", "-u", "origin", "feature/design-tokens"], in: rootRepoURL)
            // Point origin at a GitHub URL after local pushes so snapshots show provider-specific remote icons.
            _ = try await Git.run(["remote", "set-url", "origin", "https://github.com/sourcegit-org/cairn-demo.git"], in: rootRepoURL)

            _ = try await Git.run(["checkout", "main"], in: rootRepoURL)
            let helperV1 = """
            import Foundation

            enum DiffFormatting {
                static func formatCount(_ count: Int) -> String {
                    count == 1 ? "1 line" : "\\(count) lines"
                }
            }
            """
            try helperV1.write(to: rootRepoURL.appendingPathComponent("Sources/DiffFormatting.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: rootRepoURL)
            _ = try await Git.run(["commit", "-m", "Extract diff line formatting helper"], in: rootRepoURL)
            _ = try await Git.run(["merge", "--no-ff", "feature/design-tokens", "-m", "Merge branch 'feature/design-tokens'"], in: rootRepoURL)

            // Configure issue tracker rule in local git config so commit messages show clickable issue links
            _ = try await Git.run(["config", "--local", "issuetracker.github.regex", "#(\\d+)"], in: rootRepoURL)
            _ = try await Git.run(["config", "--local", "issuetracker.github.url", "https://github.com/sourcegit-org/sourcegit/issues/$1"], in: rootRepoURL)

            // One extra commit on main so HEAD is distinct from the merge commit (shows both HEAD ring and Merge + dot!)
            let changelog = "# Changelog\n\n- Added design tokens and commit graph\n"
            try changelog.write(to: rootRepoURL.appendingPathComponent("CHANGELOG.md"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: rootRepoURL)
            let commitMsg = "Document M1 design tokens in changelog (#42)\n\nSummarizes the SwiftUI token migration and commit graph lanes.\nCloses #42."
            _ = try await Git.run(["commit", "-m", commitMsg], in: rootRepoURL)
            // Add a second feature branch so sidebar demonstrates the `feature` folder grouping (2)
            _ = try await Git.run(["branch", "feature/graph-lanes", "HEAD~1"], in: rootRepoURL)
            // Add an annotated tag so the Tags sidebar section is populated
            _ = try await Git.run(["tag", "--no-sign", "-a", "v0.1.0", "HEAD~2", "-m", "Milestone M1 release"], in: rootRepoURL)

            // Create two stashes so the Stashes page shows list + changed files + diff
            let stash1Helper = """
            import Foundation

            enum DiffFormatting {
                static func formatCount(_ count: Int) -> String {
                    count == 1 ? "1 line" : "\\(count) lines"
                }

                static func formatDelta(added: Int, deleted: Int) -> String {
                    "+\\(added) -\\(deleted)"
                }
            }
            """
            try stash1Helper.write(to: rootRepoURL.appendingPathComponent("Sources/DiffFormatting.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["stash", "push", "--include-untracked", "-m", "WIP: add diff delta summary formatter"], in: rootRepoURL)

            let stash2Tokens = "enum Space {\n    static let xs = 4\n    static let sm = 8\n    static let md = 12\n}\n"
            try stash2Tokens.write(to: rootRepoURL.appendingPathComponent("Sources/Tokens.swift"), atomically: true, encoding: .utf8)
            try "Scratch notes for M3 stash browser\n".write(to: rootRepoURL.appendingPathComponent("STASH_NOTES.md"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["stash", "push", "--include-untracked", "-m", "WIP: refine spacing tokens and notes"], in: rootRepoURL)

            // Staged change
            let readmeV2 = """
            # Cairn Demo

            Native macOS git client written in SwiftUI.

            ## Features
            - Fast commit history
            - Local changes staging
            - Unified and side-by-side diffs
            - Fetch, pull, and push sheets
            """
            try readmeV2.write(to: rootRepoURL.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "README.md"], in: rootRepoURL)

            // Unstaged modified file (rich diff for unified and side-by-side)
            let appV3 = """
            import Foundation

            struct AppConfig {
                let name = "Cairn"
                let maxCommits = 1000
                let showWhitespace = false
                let enableWatcher = true
                let defaultRemote = "origin"

                func summary() -> String {
                    "\\(name) [\\(defaultRemote)] (\\(maxCommits) commits)"
                }
            }
            """
            try appV3.write(to: rootRepoURL.appendingPathComponent("Sources/AppConfig.swift"), atomically: true, encoding: .utf8)

            // Untracked file
            let notes = "Design token audit checklist\n"
            try notes.write(to: rootRepoURL.appendingPathComponent("NOTES.md"), atomically: true, encoding: .utf8)

            // Second valid repo for Welcome list
            try fm.createDirectory(at: secondRepoURL, withIntermediateDirectories: true)
            _ = try await Git.run(["init", "--initial-branch=main"], in: secondRepoURL)

            // Disposable repo paused mid-merge with an unresolved conflict for `working-copy-conflict` snapshot
            try fm.createDirectory(at: conflictRepoURL, withIntermediateDirectories: true)
            _ = try await Git.run(["init", "--initial-branch=main"], in: conflictRepoURL)
            _ = try await Git.run(["config", "user.name", "Alex Rivera"], in: conflictRepoURL)
            _ = try await Git.run(["config", "user.email", "alex@cairn.dev"], in: conflictRepoURL)
            try themeFile(accent: "default", sizes: "[11, 13, 15]", scales: "").write(to: conflictRepoURL.appendingPathComponent("Theme.swift"), atomically: true, encoding: .utf8)
            try "let zoom = 1\n".write(to: conflictRepoURL.appendingPathComponent("Zoom.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: conflictRepoURL)
            _ = try await Git.run(["commit", "-m", "Initial theme"], in: conflictRepoURL)
            _ = try await Git.run(["checkout", "-b", "feature/accent-picker"], in: conflictRepoURL)
            try themeFile(accent: "graphite", sizes: "[10, 12, 14, 18]", scales: "\n        case .compact: 0.9\n        case .large: 1.25").write(to: conflictRepoURL.appendingPathComponent("Theme.swift"), atomically: true, encoding: .utf8)
            try "let zoom = 2\n".write(to: conflictRepoURL.appendingPathComponent("Zoom.swift"), atomically: true, encoding: .utf8)
            _ = try await Git.run(["add", "-A"], in: conflictRepoURL)
            _ = try await Git.run(["commit", "-m", "Switch default accent to graphite"], in: conflictRepoURL)
            _ = try await Git.run(["checkout", "main"], in: conflictRepoURL)
            try themeFile(accent: "ocean", sizes: "[11, 13, 16]", scales: "\n        case .large: 1.2").write(to: conflictRepoURL.appendingPathComponent("Theme.swift"), atomically: true, encoding: .utf8)
            try fm.removeItem(at: conflictRepoURL.appendingPathComponent("Zoom.swift"))
            _ = try await Git.run(["add", "-A"], in: conflictRepoURL)
            _ = try await Git.run(["commit", "-m", "Switch default accent to ocean"], in: conflictRepoURL)
            _ = try? await Git.run(["merge", "feature/accent-picker"], in: conflictRepoURL)

            // Populate test recent store with 2 valid repos + 1 missing repo
            let store = RecentRepositoryStore(fileURL: URL(fileURLWithPath: storePath))
            try store.save([
                RepositoryEntry(path: rootRepoURL.path, name: "Cairn Demo"),
                RepositoryEntry(path: secondRepoURL.path, name: "Design Docs"),
                RepositoryEntry(path: missingRepoPath, name: "Archived Prototype"),
            ])

            return rootRepoURL
        } catch {
            FileHandle.standardError.write(Data("SEED error: \(error)\n".utf8))
            return nil
        }
    }
}
