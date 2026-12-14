import Foundation
import Testing
@testable import GitCore

@Test func submoduleStatusParser() {
    let out = """
    -1111111111111111111111111111111111111111 libs/uninit
    +2222222222222222222222222222222222222222 libs/moved (v1.0-3-g2222222)
     3333333333333333333333333333333333333333 libs/clean (heads/main)
    U4444444444444444444444444444444444444444 libs/conflict
     5555555555555555555555555555555555555555 path with space (heads/main)
    """
    var modules = Submodules.parseStatus(out)
    #expect(modules.map(\.status) == [.notInitialized, .revisionChanged, .normal, .unmerged, .normal])
    #expect(modules.map(\.path) == ["libs/uninit", "libs/moved", "libs/clean", "libs/conflict", "path with space"])

    Submodules.applyModules("""
    submodule.clean.path=libs/clean
    submodule.clean.url=https://example.com/clean.git
    submodule.clean.branch=main
    """, to: &modules)
    #expect(modules[2].url == "https://example.com/clean.git" && modules[2].branch == "main")

    Submodules.applyDirty(" M libs/clean\n?? other.txt\n", to: &modules)
    #expect(modules[2].status == .modified)
    #expect(modules[4].status == .normal)
}

@Test func submoduleAddUpdateRemoveRoundTrip() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-sub-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let lib = root.appendingPathComponent("lib"), app = root.appendingPathComponent("app")
    for dir in [lib, app] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await InitCommand.initialize(at: dir)
        _ = try await Git.run(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "--allow-empty", "-m", "init"], in: dir)
    }
    try await Submodules.add(url: lib.path, path: "vendor/lib", in: app)
    _ = try await Git.run(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "add lib"], in: app)
    var modules = await Submodules.load(in: app)
    #expect(modules.map(\.path) == ["vendor/lib"])
    #expect(modules.first?.status == .normal)
    #expect(modules.first?.url == lib.path)

    try "x".write(to: app.appendingPathComponent("vendor/lib/new.txt"), atomically: true, encoding: .utf8)
    modules = await Submodules.load(in: app)
    #expect(modules[0].status == .modified)

    try await Submodules.remove(path: "vendor/lib", in: app)
    #expect(await Submodules.load(in: app).isEmpty)
}
