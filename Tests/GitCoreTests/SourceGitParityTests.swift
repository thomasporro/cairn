import Foundation
import Testing
@testable import GitCore

@Suite("SourceGit Parity")
struct SourceGitParityTests {
    // MARK: - WordDiff (Models/TextInlineChange.cs + Commands/Diff.cs)

    @Test("WordDiff splits on underscore like SourceGit CharCategory")
    func wordDiffSplitsOnUnderscore() {
        let old = "let user_id = fetch_user_id()"
        let new = "let user_name = fetch_user_name()"
        let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)
        #expect(extract(old, spans: oldSpans) == ["id", "id"])
        #expect(extract(new, spans: newSpans) == ["name", "name"])
    }

    @Test("WordDiff skips mismatched delete/add block sizes")
    func wordDiffSkipsMismatchedBlockSizes() {
        let rawDiff = """
        diff --git a/A.swift b/A.swift
        index 1111111..2222222 100644
        --- a/A.swift
        +++ b/A.swift
        @@ -1,2 +1,4 @@
         let keep = true
        -let a = foo(1)
        +let b = bar(1)
        +let c = baz(2)
        +let d = qux(3)
        """
        let diff = try! #require(TextDiffCommand.parse(rawDiff).textDiff)
        let spans = WordDiff.computeSpans(for: diff)
        #expect(spans.isEmpty)
    }

    @Test("WordDiff merges adjacent spans separated by a single unchanged character")
    func wordDiffMergesSingleCharGaps() {
        let old = "let point = a.b"
        let new = "let point = x.y"
        let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)
        #expect(extract(old, spans: oldSpans) == ["a.b"])
        #expect(extract(new, spans: newSpans) == ["x.y"])
    }

    @Test("WordDiff drops highlights when line exceeds maxInlineChunksPerLine")
    func wordDiffDropsNoisyLines() {
        // 20 disjoint edits separated by 3-char unchanged segments ("___") -> 20 chunks > 16
        let old = (0..<20).map { "a\($0)" }.joined(separator: "   ")
        let new = (0..<20).map { "b\($0)" }.joined(separator: "   ")
        let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)
        #expect(oldSpans.isEmpty)
        #expect(newSpans.isEmpty)
    }

    @Test("WordDiff handles >256 tokens under 1024 bytes using linear-space Myers LCS")
    func wordDiffHandlesManyTokensWithMyers() {
        let prefix = String(repeating: "a,", count: 140)
        let old = prefix + "old"
        let new = prefix + "new"
        let (oldSpans, newSpans) = WordDiff.diffLines(old: old, new: new)
        #expect(extract(old, spans: oldSpans) == ["old"])
        #expect(extract(new, spans: newSpans) == ["new"])
    }

    // MARK: - CommitSignature (Commands/QueryCommitSignInfo.cs + Models/CommitSignInfo.cs)

    @Test("CommitSignature distinguishes U (unknown validity) from E (cannot verify)")
    func commitSignatureDistinguishesUFromE() {
        #expect(CommitSignatureStatus.unknownValidity.badgeLabel == "Valid (Unknown Trust)")
        #expect(CommitSignatureStatus.cannotVerify.badgeLabel == "Unverified")
    }

    @Test("CommitSignature does not misclassify GPG signer containing 'ssh-' as SSH")
    func commitSignatureDoesNotMisclassifyGPGWithSSHInSigner() {
        let gpgOutput = """
        G
        Alice <ssh-admin@example.com>
        4AEE18F83AFDEB23
        ultimate
        gpg: Good signature from "Alice <ssh-admin@example.com>" [ultimate]
        """
        let parsed = CommitSignatureCommand.parse(gpgOutput)
        #expect(parsed?.format == .gpg)
    }

    // MARK: - FileChangeTree (ViewModels/ChangeTreeNode.cs)

    @Test("FileChangeTree supports compactFolders toggle and deterministic tie-breaking")
    func fileChangeTreeCompactToggleAndDeterministicSort() {
        let paths = ["a/b/c.swift", "v01/x.swift", "v1/y.swift"]
        let uncompacted = FileChangeTree.build(from: paths, compactFolders: false, id: { $0 }, path: { $0 })
        #expect(uncompacted.first?.name == "a")
        #expect(uncompacted.first?.children.first?.name == "b")

        let compacted = FileChangeTree.build(from: paths, compactFolders: true, id: { $0 }, path: { $0 })
        #expect(compacted.first?.name == "a/b")

        // Deterministic ordering regardless of input order or Dictionary hash seed
        let reversed = FileChangeTree.build(from: paths.reversed(), compactFolders: true, id: { $0 }, path: { $0 })
        #expect(compacted.map(\.name) == reversed.map(\.name))
    }

    // MARK: - CommitSearch (Commands/QueryCommits.cs + IsCommitSHA.cs)

    @Test("CommitSearch message mode guards whitespace-only query and SHA search populates isCurrentHead")
    func commitSearchEdgeCases() async throws {
        let wsArgs = CommitSearch.args(query: "   ", mode: .message, onlyCurrentBranch: true)
        #expect(!wsArgs.contains("--all-match"))
        #expect(wsArgs.contains("--grep=   "))

        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-parity-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repo) }

        _ = try await Git.run(["init", "-b", "main"], in: repo)
        _ = try await Git.run(["config", "user.name", "Alice"], in: repo)
        _ = try await Git.run(["config", "user.email", "alice@example.com"], in: repo)
        try "hi\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        _ = try await Git.run(["add", "-A"], in: repo)
        _ = try await Git.run(["commit", "-m", "Init"], in: repo)

        let headSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let treeSHA = try await Git.run(["rev-parse", "HEAD^{tree}"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

        let found = try await CommitSearch.search(query: headSHA, mode: .sha, onlyCurrentBranch: false, in: repo)
        #expect(found.count == 1)
        #expect(found.first?.sha == headSHA)
        #expect(found.first?.isCurrentHead == true)

        // Non-commit object SHA returns empty (matching IsCommitSHA.cs)
        let notCommit = try await CommitSearch.search(query: treeSHA, mode: .sha, onlyCurrentBranch: false, in: repo)
        #expect(notCommit.isEmpty)
    }

    // MARK: - HistoryFilter (Models/RepositoryUIStates.cs)

    @Test("HistoryFilter normalizes short branch names in --decorate-refs-exclude")
    func historyFilterNormalizesDecorateRefsExclude() {
        let filters = [
            HistoryFilter(pattern: "feature/foo", type: .localBranch, mode: .excluded),
            HistoryFilter(pattern: "origin/dev", type: .remoteBranch, mode: .excluded),
        ]
        let args = HistoryFilter.buildLogRefArgs(filters: filters)
        #expect(args.contains("--decorate-refs-exclude=refs/heads/feature/foo"))
        #expect(args.contains("--decorate-refs-exclude=refs/remotes/origin/dev"))
    }

    // MARK: - TextDiff LFS Pointer (Commands/Diff.cs)

    @Test("A file moved out of Git LFS shows its text, not only the old object")
    func leavingLFSIsATextDiff() {
        let result = TextDiffCommand.parse("""
        @@ -1,3 +1,2 @@
        -version https://git-lfs.github.com/spec/v1
        -oid sha256:aaaa
        -size 12
        +real content
        +second line
        """)
        #expect(result.lfsDiff == nil)
        #expect(result.textDiff?.addedLines == 2)
    }

    @Test("TextDiff parses Git LFS pointer diffs into LFSDiff")
    func textDiffParsesLFSPointer() {
        let rawDiff = """
        diff --git a/hero.png b/hero.png
        index 1111111..2222222 100644
        --- a/hero.png
        +++ b/hero.png
        @@ -1,3 +1,3 @@
         version https://git-lfs.github.com/spec/v1
        -oid sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        -size 1024
        +oid sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
        +size 2048
        """
        let result = TextDiffCommand.parse(rawDiff)
        #expect(result.textDiff == nil)
        #expect(result.lfsDiff == LFSDiff(
            oldOid: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            oldSize: 1024,
            newOid: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
            newSize: 2048
        ))
    }

    // MARK: - AvatarResolver (Models/AvatarManager.cs + Azure DevOps)

    @Test("AvatarResolver handles noreply@github.com and legacy visualstudio.com commits URL")
    func avatarResolverParity() {
        #expect(
            AvatarResolver.avatarURL(for: "noreply@github.com", size: 128)?.absoluteString
                == "https://avatars.githubusercontent.com/github?s=128"
        )

        let legacyCtx = GitHostingContext(
            provider: .azureDevOps,
            webHost: "myorg.visualstudio.com",
            webURL: URL(string: "https://myorg.visualstudio.com/MyProj/_git/MyRepo")!,
            organization: "myorg",
            project: "MyProj",
            repository: "MyRepo"
        )
        let commitsURL = AvatarResolver.azureDevOpsCommitsURL(email: "dev@example.com", context: legacyCtx)
        #expect(commitsURL?.absoluteString.hasPrefix("https://myorg.visualstudio.com/MyProj/_apis/git/repositories/MyRepo/commits?") == true)
    }

    @Test("GitHub avatars are looked up in the repository's commits")
    func gitHubCommitsURL() throws {
        func url(_ remote: String) throws -> String? {
            let context = try #require(GitHostingService.hostingContext(for: remote))
            return AvatarResolver.gitHubCommitsURL(email: " Dev+x@Example.com", context: context)?.absoluteString
        }
        #expect(try url("git@github.com:contoso/app.git") == "https://api.github.com/repos/contoso/app/commits?author=dev%2Bx@example.com&per_page=1")
        #expect(try url("https://github.contoso.com/team/app") == "https://github.contoso.com/api/v3/repos/team/app/commits?author=dev%2Bx@example.com&per_page=1")
        #expect(try url("https://gitlab.com/contoso/app") == nil)
    }

    // MARK: - CommandPalette (Models/NumericSort.cs + QueryRevisionFileNames.cs)

    @Test("NumericSort uses decimal digits only and RevisionFileNames strips CR")
    func commandPaletteParity() {
        // Non-ASCII fraction ½ should not be treated as a decimal digit run
        #expect(NumericSort.compare("v1", "v10") < 0)
        #expect(NumericSort.compare("v½", "v2") != 0)
        #expect(RevisionFileNames.parse("a.swift\r\nb/c.swift\r\n") == ["a.swift", "b/c.swift"])
    }

    @Test("The ASCII shortcut of NumericSort orders exactly like the character version")
    func numericSortShortcut() {
        var random = SystemRandomNumberGenerator()
        let alphabet = Array("aAbZ019./_-[ ")
        func name() -> String { String((0..<Int.random(in: 0...6, using: &random)).map { _ in alphabet.randomElement(using: &random)! }) }
        for _ in 0..<5_000 {
            let (l, r) = (name(), name())
            #expect(NumericSort.compare(l, r).signum() == NumericSort.compareCharacters(l, r).signum(), "\(l) vs \(r)")
        }
    }

    // MARK: - WorkspaceStore (ViewModels/Workspace.cs)

    @Test("Workspace decodes legacy JSON and normalizes stale activeRepo")
    func workspaceParity() throws {
        let id = UUID()
        let legacyJSON = """
        {"id":"\(id.uuidString)","name":"Work","color":"blue","repos":["/tmp/a"],"activeRepo":"/tmp/missing"}
        """
        let ws = try JSONDecoder().decode(Workspace.self, from: Data(legacyJSON.utf8))
        #expect(ws.restoreOnStartup == true)
        #expect(ws.defaultCloneDir == "")

        let state = WorkspaceState(workspaces: [ws], activeWorkspaceID: id)
        #expect(state.activeWorkspace.activeRepo == "/tmp/a")
    }

    private func extract(_ text: String, spans: [InlineChangeSpan]) -> [String] {
        let utf8 = text.utf8
        return spans.map { span in
            let start = utf8.index(utf8.startIndex, offsetBy: span.start)
            let end = utf8.index(utf8.startIndex, offsetBy: span.end)
            return String(text[start..<end])
        }
    }
}
