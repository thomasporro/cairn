import Darwin
import Foundation
import Testing
@testable import GitCore

@Suite("Performance & Caching")
struct PerformanceTests {
    /// CI runners are several times slower than a Mac on a desk.
    private static let slack = ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 5

    @Test func boundedLRUEvictsLeastRecentlyUsedAndPromotesOnGet() {
        var cache = BoundedLRU<String, Int>(capacity: 3)
        cache.set("a", value: 1)
        cache.set("b", value: 2)
        cache.set("c", value: 3)
        #expect(cache.count == 3)

        // Touch "a" so "b" becomes least recently used.
        #expect(cache.get("a") == 1)
        cache.set("d", value: 4)
        #expect(cache.count == 3)
        #expect(cache.get("b") == nil)
        #expect(cache.get("a") == 1)
        #expect(cache.get("c") == 3)
        #expect(cache.get("d") == 4)

        // Updating an existing key keeps capacity and updates value.
        cache.set("c", value: 30)
        #expect(cache.get("c") == 30)
        #expect(cache.count == 3)

        // Removal and reuse of freed slots.
        #expect(cache.remove("a") == 1)
        #expect(cache.count == 2)
        cache.set("e", value: 5)
        cache.set("f", value: 6)
        #expect(cache.count == 3)
        #expect(cache.get("d") == nil)
        #expect(cache.get("f") == 6)

        cache.removeAll()
        #expect(cache.isEmpty)
    }

    @Test func asyncLRUCacheEnforcesBoundUnderConcurrency() async {
        let cache = AsyncLRUCache<Int, String>(capacity: 16)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    await cache.set(i, value: "v\(i)")
                    _ = await cache.get(i / 2)
                }
            }
        }
        let finalCount = await cache.count
        #expect(finalCount <= 16)
    }

    @Test func filterPathsPrioritizesFilenameAndCapsLimitOnLargeList() {
        var paths: [String] = []
        paths.reserveCapacity(10_000)
        for i in 0..<10_000 {
            paths.append("packages/mod\(i / 100)/src/file\(i).ts")
        }
        paths.append("apps/web/src/needle.ts")
        paths.append("apps/needle/src/other.ts")

        let clock = ContinuousClock()
        var matches: [RevisionTreeNode] = []
        let elapsed = clock.measure {
            matches = RevisionFiles.filterPaths(paths, query: "needle", limit: 100)
        }
        #expect(matches.map(\.path) == ["apps/web/src/needle.ts", "apps/needle/src/other.ts"])
        #expect(elapsed < .seconds(1 * Self.slack))

        let capped = RevisionFiles.filterPaths(paths, query: "file", limit: 50)
        #expect(capped.count == 50)
    }

    @Test func commitGraphAndBinarySearchHandleTenThousandCommitsQuickly() {
        let count = 10_000
        var commits: [Commit] = []
        commits.reserveCapacity(count)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 0..<count {
            let sha = String(format: "%040x", i)
            var parents: [String] = []
            if i + 1 < count {
                parents.append(String(format: "%040x", i + 1))
            }
            if i % 25 == 0 && i + 5 < count {
                parents.append(String(format: "%040x", i + 5))
            }
            commits.append(Commit(
                sha: sha,
                parents: parents,
                refs: i == 0 ? ["main"] : [],
                author: "Dev",
                email: "dev@example.com",
                date: baseDate.addingTimeInterval(Double(-i * 60)),
                subject: "Commit \(i)",
                isCurrentHead: i == 0
            ))
        }

        let clock = ContinuousClock()
        var graph = CommitGraph.empty
        let elapsed = clock.measure {
            graph = CommitGraph.generate(commits: commits)
        }

        #expect(graph.dots.count == count)
        #expect(graph.rowLayouts.count == count)
        #expect(graph.dots[0].type == .head)
        #expect(elapsed < .seconds(2 * Self.slack))

        // Verify CommitGraph.firstPointIndex binary search matches linear scan.
        for path in graph.paths.prefix(20) {
            for targetY in stride(from: 0.0, through: Double(count), by: 500.0) {
                let binary = CommitGraph.firstPointIndex(in: path.points, minY: targetY)
                let linear = path.points.firstIndex(where: { $0.y >= targetY }) ?? path.points.count
                #expect(binary == linear)
            }
        }
    }

    @Test func logParserHandlesTenThousandLinesQuickly() {
        var lines: [String] = []
        lines.reserveCapacity(10_000)
        for i in 0..<10_000 {
            let dec = i == 0 ? "HEAD -> refs/heads/main, refs/remotes/origin/main" : ""
            lines.append("sha\(i)\0parent\(i)\0\(dec)\0Author\0a@b.com\01700000000\0Subject line \(i)")
        }
        let raw = lines.joined(separator: "\n")

        let clock = ContinuousClock()
        var parsed: [Commit] = []
        let elapsed = clock.measure {
            parsed = Log.parse(raw)
        }
        #expect(parsed.count == 10_000)
        #expect(parsed[0].isCurrentHead == true)
        #expect(parsed[0].refs == ["main", "origin/main"])
        #expect(parsed[1].isCurrentHead == false)
        #expect(parsed[1].refs.isEmpty)
        #expect(elapsed < .seconds(2 * Self.slack))
    }

    // MARK: - Opt-in release benchmark against /tmp/t3code (RUN_BENCH=1)

    private static func rssMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / (1024 * 1024)
    }

    private static func ms(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds) * 1000.0 + Double(c.attoseconds) / 1e15
    }

    @Test func benchmarkT3Code() async throws {
        guard ProcessInfo.processInfo.environment["RUN_BENCH"] == "1" else { return }
        let repo = URL(fileURLWithPath: "/tmp/t3code")
        guard FileManager.default.fileExists(atPath: repo.path) else { return }
        let clock = ContinuousClock()

        print(String(format: "BENCH start RSS=%.1f MB", Self.rssMB()))

        // 1a. Lazy RevisionFiles.directory (root + nested folder)
        var rootNodes: [RevisionTreeNode] = []
        let tRoot = try await clock.measure {
            rootNodes = try await RevisionFiles.directory(revision: "HEAD", path: "", in: repo)
        }
        var nestedNodes: [RevisionTreeNode] = []
        let tNested = try await clock.measure {
            nestedNodes = try await RevisionFiles.directory(revision: "HEAD", path: "apps/server/src", in: repo)
        }
        print(String(format: "BENCH RevisionFiles.directory(root): %.1fms entries=%d RSS=%.1f MB",
                     Self.ms(tRoot), rootNodes.count, Self.rssMB()))
        print(String(format: "BENCH RevisionFiles.directory(apps/server/src): %.1fms entries=%d",
                     Self.ms(tNested), nestedNodes.count))

        // 1b. Lazy search (allFilePaths + filterPaths)
        var allPaths: [String] = []
        let tAllPaths = try await clock.measure {
            allPaths = try await RevisionFiles.allFilePaths(revision: "HEAD", in: repo)
        }
        var filtered: [RevisionTreeNode] = []
        let tFilter = clock.measure {
            filtered = RevisionFiles.filterPaths(allPaths, query: "GitManager")
        }
        print(String(format: "BENCH RevisionFiles.search('GitManager'): listPaths=%.1fms (%d files) filter=%.1fms hits=%d",
                     Self.ms(tAllPaths), allPaths.count, Self.ms(tFilter), filtered.count))

        // 1c. Optimized full parseTree (for comparison)
        let rawTree = try await Git.run(RevisionFiles.treeArgs(revision: "HEAD"), in: repo)
        let tParseTree = clock.measure {
            _ = RevisionFiles.parseTree(rawTree)
        }
        print(String(format: "BENCH RevisionFiles.parseTree(40k entries, optimized): %.1fms", Self.ms(tParseTree)))

        // 2. RepositorySnapshot.load (default 2k, includes off-main BranchTree)
        var snapshot = RepositorySnapshot()
        let tSnap = try await clock.measure {
            snapshot = try await RepositorySnapshot.load(in: repo)
        }
        print(String(format: "BENCH RepositorySnapshot.load(2k): total=%.1fms commits=%d branches=%d tags=%d RSS=%.1f MB",
                     Self.ms(tSnap), snapshot.commits.count, snapshot.branches.count, snapshot.tags.count, Self.rssMB()))
        // What History waits for: the same snapshot without `git status`.
        let tHistory = try await clock.measure {
            _ = try await RepositorySnapshot.load(in: repo, includeLocalChanges: false)
        }
        print(String(format: "BENCH RepositorySnapshot.load(2k, no status): total=%.1fms", Self.ms(tHistory)))

        // 3. Log + CommitGraph at 2,000 and 19,000 commits
        for limit in [2000, 19000] {
            var logRaw = ""
            let tLogGit = try await clock.measure {
                logRaw = try await Git.run(Log.args(ref: nil, limit: limit), in: repo)
            }
            var commits: [Commit] = []
            let tLogParse = clock.measure {
                commits = Log.parse(logRaw)
            }
            var graph = CommitGraph.empty
            let tGraph = clock.measure {
                graph = CommitGraph.generate(commits: commits)
            }
            print(String(format: "BENCH History(%d commits): gitLog=%.1fms parse=%.1fms CommitGraph.generate=%.1fms paths=%d links=%d RSS=%.1f MB",
                         commits.count, Self.ms(tLogGit), Self.ms(tLogParse), Self.ms(tGraph),
                         graph.paths.count, graph.links.count, Self.rssMB()))
        }

        // 4. Cached vs uncached TextDiff, Blame (pinned SHA), CommitSearch
        let headSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let diffFile = FileChange(status: "M", path: "apps/server/src/git/GitManager.ts")
        let commit = Commit(sha: "247c16c08a9f154bf1c714513266737e171a0d02", parents: [], refs: [], author: "", email: "", date: .now, subject: "")
        await TextDiffCommand.clearCache()
        let tDiffCold = await clock.measure {
            _ = await TextDiffCommand.load(for: .commit(commit, diffFile), in: repo)
        }
        let tDiffWarm = await clock.measure {
            _ = await TextDiffCommand.load(for: .commit(commit, diffFile), in: repo)
        }
        print(String(format: "BENCH TextDiff(GitManager.ts): cold=%.1fms cached=%.3fms", Self.ms(tDiffCold), Self.ms(tDiffWarm)))

        await Blame.clearCache()
        let tBlameCold = try await clock.measure {
            _ = try await Blame.load(file: "apps/server/src/git/GitManager.ts", revision: headSHA, in: repo)
        }
        let tBlameWarm = try await clock.measure {
            _ = try await Blame.load(file: "apps/server/src/git/GitManager.ts", revision: headSHA, in: repo)
        }
        print(String(format: "BENCH Blame(GitManager.ts): cold=%.1fms cached=%.3fms", Self.ms(tBlameCold), Self.ms(tBlameWarm)))

        await CommitSearch.clearCache()
        let tSearchCold = try await clock.measure {
            _ = try await CommitSearch.search(query: "perf", mode: .message, onlyCurrentBranch: false, in: repo)
        }
        let tSearchWarm = try await clock.measure {
            _ = try await CommitSearch.search(query: "perf", mode: .message, onlyCurrentBranch: false, in: repo)
        }
        print(String(format: "BENCH CommitSearch('perf'): cold=%.1fms cached=%.3fms", Self.ms(tSearchCold), Self.ms(tSearchWarm)))

        // 5. ⌘K palette: what one keystroke ranks on the main actor.
        let names = try await RevisionFileNames.load(in: repo)
        for query in ["g", "gitman"] {
            let tFiles = clock.measure { _ = PaletteFilter.ranked(names, filter: query) { [$0] } }
            let tBranches = clock.measure { _ = PaletteFilter.checkoutBranches(snapshot.branches, filter: query) }
            print(String(format: "BENCH Palette('%@'): files(%d)=%.1fms checkoutBranches(%d)=%.1fms",
                         query, names.count, Self.ms(tFiles), snapshot.branches.count, Self.ms(tBranches)))
        }

        // 6. Statistics page: the log off the main actor, then what its body computes on it.
        var stats: [StatCommit] = []
        let tStatLog = try await clock.measure { stats = try await StatisticsLog.load(in: repo, withFiles: true) }
        let tBuild = clock.measure { _ = StatisticsCommand.build(stats) }
        let tDetail = clock.measure { _ = StatisticsDetail(commits: stats, period: .all, authorKey: nil) }
        let tDaily = clock.measure { _ = StatisticsDetail.dailyCounts(stats, authorKey: nil) }
        let key = stats.first?.authorKey ?? ""
        let tAuthor = clock.measure { _ = StatisticsDetail.author(key, in: stats, period: .all) }
        print(String(format: "BENCH Statistics(%d commits): log+files=%.1fms build=%.1fms detail=%.1fms heatmap=%.1fms author=%.1fms",
                     stats.count, Self.ms(tStatLog), Self.ms(tBuild), Self.ms(tDetail), Self.ms(tDaily), Self.ms(tAuthor)))

        // 7. File History of a busy file.
        let tFileHistory = try await clock.measure {
            _ = try await FileHistory.load(path: "apps/server/src/git/GitManager.ts", in: repo)
        }
        print(String(format: "BENCH FileHistory(GitManager.ts): %.1fms", Self.ms(tFileHistory)))

        // 8. Recover Lost Work: the copy saved before a command that loses work, on a clone with changes.
        if let dirtyPath = ProcessInfo.processInfo.environment["BENCH_DIRTY"] {
            let dirty = URL(fileURLWithPath: dirtyPath)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-bench-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            var settings = RecoveryStore.Settings()
            settings.isEnabled = true
            settings.timeout = .seconds(60)
            let store = RecoveryStore(root: root, settings: settings)
            if ProcessInfo.processInfo.environment["BENCH_PREPARE"] != nil {
                let t = await clock.measure {
                    store.prepare(in: dirty)
                    // An empty copy waits for the store's queue, so it ends when `prepare` does.
                    _ = try? await store.capture(RecoveryPlan(title: "wait", files: .none), in: dirty)
                }
                print(String(format: "BENCH Recovery prepare: %.1fms", Self.ms(t)))
            }
            for args in [["reset", "--hard", "HEAD"], ["reset", "--hard", "HEAD"], ["branch", "-D", "main"]] {
                let plan = try #require(RecoveryPlan.parse(args))
                let t = try await clock.measure { _ = try await store.capture(plan, in: dirty) }
                print(String(format: "BENCH Recovery(%@): %.1fms", args.joined(separator: " "), Self.ms(t)))
            }
        }
    }
}
