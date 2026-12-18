import Foundation
import Testing
@testable import GitCore

@Test func binaryDiffsReportOldAndNewSizesForEveryTarget() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("binary-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func write(_ name: String, bytes count: Int) throws {
        try Data((0..<count).map { UInt8($0 % 256) }).write(to: repo.appendingPathComponent(name))
    }
    func sizes(_ target: DiffTarget) async -> BinaryDiffInfo? {
        let result = await TextDiffCommand.load(for: target, in: repo, contextLines: 3)
        #expect(result.isBinary)
        return result.binaryInfo
    }
    _ = try await Git.run(["init", "-q"], in: repo)
    try write("b.bin", bytes: 10)
    _ = try await Git.run(["add", "b.bin"], in: repo)
    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "base"], in: repo)

    try write("b.bin", bytes: 25)
    try write("new.bin", bytes: 7)
    let modified = LocalChange(index: .none, workTree: .modified, path: "b.bin")
    #expect(await sizes(.local(modified, isStaged: false)) == BinaryDiffInfo(oldSize: 10, newSize: 25))
    let untracked = LocalChange(index: .none, workTree: .untracked, path: "new.bin")
    #expect(await sizes(.local(untracked, isStaged: false)) == BinaryDiffInfo(oldSize: 0, newSize: 7))

    _ = try await Git.run(["add", "b.bin"], in: repo)
    let staged = LocalChange(index: .modified, workTree: .none, path: "b.bin")
    #expect(await sizes(.local(staged, isStaged: true)) == BinaryDiffInfo(oldSize: 10, newSize: 25))

    _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "grow"], in: repo)
    let file = FileChange(status: "M", path: "b.bin")
    #expect(await sizes(.revisions(base: "HEAD~1", target: "HEAD", file: file)) == BinaryDiffInfo(oldSize: 10, newSize: 25))
}
