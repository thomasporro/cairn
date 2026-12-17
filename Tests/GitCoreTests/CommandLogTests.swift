import Foundation
import Testing
@testable import GitCore

@Test func gitRunsAreLoggedWithArgsDurationAndExitCode() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-log-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try await InitCommand.initialize(at: dir)
    _ = try? await Git.run(["rev-parse", "--verify", "no-such-ref-\(dir.lastPathComponent)"], in: dir)

    let mine = CommandLog.shared.entries().filter { $0.directory == dir.path }
    #expect(mine.map { $0.args.first } == ["init", "rev-parse"])
    #expect(mine[0].exitCode == 0 && mine[1].exitCode != 0)
    #expect(mine[1].output.contains("fatal") && mine.allSatisfy { $0.duration > 0 })
    #expect(mine[1].commandLine.hasPrefix("git rev-parse --verify no-such-ref-"))
}

@Test func commandLogKeepsOnlyTheNewestEntries() {
    let log = CommandLog(limit: 2)
    for i in 0..<3 {
        log.record(args: ["\(i)"], directory: URL(fileURLWithPath: "/r"), start: Date(), exitCode: 0, stdout: String(repeating: "x", count: CommandLog.outputLimit + 5), stderr: "")
    }
    #expect(log.entries().map(\.args) == [["1"], ["2"]])
    #expect(log.entries()[0].output.hasSuffix("…"))
}

/// More commands at once than GCD has worker threads (64): each must finish without waiting for a second worker.
@Test(.timeLimit(.minutes(1))) func manyGitRunsAtOnceFinish() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<160 {
            group.addTask {
                if index.isMultiple(of: 2) {
                    _ = try await Git.run(["--version"], in: FileManager.default.temporaryDirectory)
                } else {
                    try await Git.runStreaming(["--version"], in: FileManager.default.temporaryDirectory) { _ in }
                }
            }
        }
        try await group.waitForAll()
    }
}
