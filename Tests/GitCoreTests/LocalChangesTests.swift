import Foundation
import Testing
@testable import GitCore

@Test func localChangesArgsMatchCSharp() {
    #expect(LocalChanges.args() == [
        "--no-optional-locks",
        "-c", "core.untrackedCache=true",
        "-c", "status.showUntrackedFiles=all",
        "status", "-uall", "--ignore-submodules=dirty", "--porcelain",
    ])
    #expect(LocalChanges.args(includeUntracked: false, noOptionalLocks: false) == [
        "status", "-uno", "--ignore-submodules=dirty", "--porcelain",
    ])
}

@Test func parsesPorcelainLocalChanges() {
    let output = """
     M modified.swift
    M  staged_mod.swift
    MM both_mod.swift
    A  added.swift
    AM added_then_mod.swift
     D deleted_wt.swift
    D  deleted_idx.swift
    R  old.swift -> new.swift
    RM "old name.swift" -> "new name.swift"
    C  src.swift -> copy.swift
     T symlink.txt
    ?? untracked.txt
    UU conflict_both_mod.txt
    AA conflict_both_add.txt
    DD conflict_both_del.txt
    AU conflict_au.txt
    UD conflict_ud.txt
    UA conflict_ua.txt
    DU conflict_du.txt
    """

    let changes = LocalChanges.parse(output)
    #expect(changes.count == 19)

    let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })

    #expect(byPath["modified.swift"]?.index == ChangeState.none)
    #expect(byPath["modified.swift"]?.workTree == .modified)

    #expect(byPath["staged_mod.swift"]?.index == .modified)
    #expect(byPath["staged_mod.swift"]?.workTree == ChangeState.none)

    #expect(byPath["both_mod.swift"]?.index == .modified)
    #expect(byPath["both_mod.swift"]?.workTree == .modified)

    #expect(byPath["added.swift"]?.index == .added)
    #expect(byPath["added.swift"]?.workTree == ChangeState.none)

    #expect(byPath["added_then_mod.swift"]?.index == .added)
    #expect(byPath["added_then_mod.swift"]?.workTree == .modified)

    #expect(byPath["deleted_wt.swift"]?.index == ChangeState.none)
    #expect(byPath["deleted_wt.swift"]?.workTree == .deleted)

    #expect(byPath["deleted_idx.swift"]?.index == .deleted)
    #expect(byPath["deleted_idx.swift"]?.workTree == ChangeState.none)

    #expect(byPath["new.swift"]?.index == .renamed)
    #expect(byPath["new.swift"]?.originalPath == "old.swift")

    #expect(byPath["new name.swift"]?.index == .renamed)
    #expect(byPath["new name.swift"]?.workTree == .modified)
    #expect(byPath["new name.swift"]?.originalPath == "old name.swift")

    #expect(byPath["copy.swift"]?.index == .copied)
    #expect(byPath["copy.swift"]?.originalPath == "src.swift")

    #expect(byPath["symlink.txt"]?.workTree == .typeChanged)

    #expect(byPath["untracked.txt"]?.index == ChangeState.none)
    #expect(byPath["untracked.txt"]?.workTree == .untracked)

    #expect(byPath["conflict_both_mod.txt"]?.isConflicted == true)
    #expect(byPath["conflict_both_mod.txt"]?.conflictReason == .bothModified)
    #expect(byPath["conflict_both_add.txt"]?.conflictReason == .bothAdded)
    #expect(byPath["conflict_both_del.txt"]?.conflictReason == .bothDeleted)
    #expect(byPath["conflict_au.txt"]?.conflictReason == .addedByUs)
    #expect(byPath["conflict_ud.txt"]?.conflictReason == .deletedByThem)
    #expect(byPath["conflict_ua.txt"]?.conflictReason == .addedByThem)
    #expect(byPath["conflict_du.txt"]?.conflictReason == .deletedByUs)
}

@Test func watcherClassifiesPaths() {
    #expect(RepoWatcher.classify(relativePath: "src/main.swift") == [.workingCopy])
    #expect(RepoWatcher.classify(relativePath: ".git/index") == [.workingCopy])
    #expect(RepoWatcher.classify(relativePath: ".git/HEAD") == [.refs, .workingCopy])
    #expect(RepoWatcher.classify(relativePath: ".git/refs/heads/main") == [.refs, .workingCopy])
    #expect(RepoWatcher.classify(relativePath: ".git/index.lock").isEmpty)
    #expect(RepoWatcher.classify(relativePath: ".git/lfs/objects/abc").isEmpty)
}

@Test func watcherDetectsFileChangeWithinOneSecond() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-watch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let semaphore = DispatchSemaphore(value: 0)
    let watcher = RepoWatcher(repoURL: dir, debounceInterval: 0.1) { event in
        if event.contains(.workingCopy) {
            semaphore.signal()
        }
    }
    watcher.start()
    defer { watcher.stop() }

    // Give FSEvents a brief moment to register the stream, then write a file.
    try await Task.sleep(for: .milliseconds(100))
    let start = Date()
    try Data("hello".utf8).write(to: dir.appendingPathComponent("file.txt"))

    let waited = await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            let result = semaphore.wait(timeout: .now() + 1.5)
            cont.resume(returning: result == .success)
        }
    }
    let elapsed = Date().timeIntervalSince(start)
    #expect(waited)
    #expect(elapsed < 1.5)
}
