import Testing
@testable import GitCore

struct FileTitleTests {
    @Test(arguments: [
        ("README.md", "", "README.md", "", "README.md"),
        ("Sources/App/Main.swift", "", "Main.swift", "Sources/App", "Sources/App/Main.swift"),
        ("a/New.swift", "a/Old.swift", "New.swift", "← Old.swift", "a/Old.swift → a/New.swift"),
        ("b/File.swift", "a/File.swift", "File.swift", "← a/File.swift", "a/File.swift → b/File.swift"),
        ("a/New.swift", "/dev/null", "New.swift", "a", "a/New.swift"),
    ])
    func title(path: String, original: String, name: String, detail: String, full: String) {
        let title = FileTitle(path: path, originalPath: original)
        #expect(title.name == name)
        #expect(title.detail == detail)
        #expect(title.full == full)
    }

    @Test func sizeChange() {
        #expect(SizeChange.text(old: 1_000_000, new: 3_000_000).contains("(+"))
        #expect(SizeChange.text(old: 3_000_000, new: 1_000_000).contains("(−"))
        #expect(SizeChange.text(old: 5_000, new: 5_000).hasSuffix("same size"))
        #expect(!SizeChange.text(old: nil, new: 5_000).contains("→"))
        #expect(SizeChange.text(old: nil, new: 5_000) == SizeChange.text(old: 5_000, new: nil))
    }
}
