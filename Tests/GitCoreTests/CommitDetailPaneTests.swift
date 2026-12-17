import Foundation
import Testing
@testable import GitCore

private func details(message: String) -> CommitDetails {
    CommitDetails(
        sha: "a", parents: [], refs: [],
        authorName: "A", authorEmail: "a@x", authorDate: .distantPast,
        committerName: "A", committerEmail: "a@x", committerDate: .distantPast,
        subject: "s", fullMessage: message
    )
}

@Test func diffStatSumsTextBinaryAndRenamedFiles() {
    let stat = DiffStat.parse("10\t2\ta b.txt\0-\t-\tlogo.png\0003\t4\t\0old.txt\0new.txt\0001\t0\tz.txt\0")
    #expect(stat == DiffStat(added: 14, deleted: 6))
    #expect(DiffStat.parse("") == DiffStat(added: 0, deleted: 0))
    #expect(DiffStat(added: 0, deleted: 0).addedFraction == nil)
    #expect(DiffStat(added: 3, deleted: 1).addedFraction == 0.75)
}

@Test func diffStatUsesTheSameBaseAsTheChangedFileList() {
    let child = Commit(sha: "c", parents: ["p"], refs: [], author: "", email: "", date: .distantPast, subject: "")
    let root = Commit(sha: "r", parents: [], refs: [], author: "", email: "", date: .distantPast, subject: "")
    #expect(DiffStat.args(for: child) == ["diff", "--numstat", "-M", "-z", "p", "c", "--"])
    #expect(DiffStat.args(for: root).contains("--root"))
    #expect(DiffStat.args(for: root).contains("--numstat"))
}

@Test func commitBodyIsTheMessageAfterTheFirstParagraph() {
    #expect(details(message: "Subject").body == "")
    #expect(details(message: "Subject\n\nBody one\n\nBody two").body == "Body one\n\nBody two")
    #expect(details(message: "Wrapped\nsubject\n \nBody").body == "Body")
}

@Test func parsesParentSubjects() {
    #expect(CommitDetailCommand.parseSubjects("aaa\0First\nbbb\0\n") == ["aaa": "First", "bbb": ""])
}

@Test func lineCountIgnoresTheFinalNewline() {
    #expect(RevisionFiles.lineCount(of: "") == 0)
    #expect(RevisionFiles.lineCount(of: "a") == 1)
    #expect(RevisionFiles.lineCount(of: "a\nb\n") == 2)
    #expect(RevisionFiles.lineCount(of: "a\r\n\r\nb") == 3)
}

@Test func hunkStepsFromTheLastJumpOrFromWhatIsOnScreen() {
    let starts = [0, 20, 40]
    // Nothing jumped to yet: the first hunk is already on screen.
    #expect(HunkNavigation.step(starts: starts, active: nil, visible: 0...10, delta: 1) == 1)
    #expect(HunkNavigation.step(starts: starts, active: 1, visible: 20...30, delta: 1) == 2)
    // Last hunks share one screen: keep moving although the scroll position is stuck.
    #expect(HunkNavigation.step(starts: starts, active: 1, visible: 15...45, delta: 1) == 2)
    #expect(HunkNavigation.step(starts: starts, active: 2, visible: 15...45, delta: 1) == 2)
    // Scrolled away by hand: start again from the top row.
    #expect(HunkNavigation.step(starts: starts, active: 0, visible: 25...35, delta: 1) == 2)
    #expect(HunkNavigation.step(starts: starts, active: 0, visible: 25...35, delta: -1) == 1)
    #expect(HunkNavigation.step(starts: [], active: nil, visible: nil, delta: 1) == nil)
}

@Test func containingRefsAreGroupedWithoutRemoteHeads() async throws {
    let refs = ContainingRefs(parsing: """
    refs/heads/feature/a
    refs/heads/main
    refs/remotes/origin/HEAD
    refs/remotes/origin/main
    refs/stash
    refs/tags/v1.0

    """)
    #expect(refs.localBranches == ["feature/a", "main"])
    #expect(refs.remoteBranches == ["origin/main"])
    #expect(refs.tags == ["v1.0"])
    #expect(!refs.isEmpty && ContainingRefs(parsing: "refs/stash\n").isEmpty)
    #expect(ContainingRefs.args(for: "abc") == ["for-each-ref", "--format=%(refname)", "--contains", "abc"])
}
