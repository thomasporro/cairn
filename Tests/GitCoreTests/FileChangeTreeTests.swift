import Foundation
import Testing
@testable import GitCore

@Suite("FileChangeTree")
struct FileChangeTreeTests {
    @Test("Compacts single-child folder chains and sorts folders before files")
    func compactsAndSorts() {
        let files = [
            FileChange(status: "M", path: "README.md"),
            FileChange(status: "M", path: "Sources/MboxCore/Maildir.swift"),
            FileChange(status: "M", path: "Sources/MboxCore/MailboxSource.swift"),
            FileChange(status: "A", path: ".agents/skills/mbox/SKILL.md"),
        ]

        let tree = FileChangeTree.build(from: files, id: \.id, path: \.path)
        #expect(tree.count == 3)
        #expect(tree[0].name == ".agents/skills/mbox")
        #expect(tree[0].path == ".agents/skills/mbox")
        if case .folder(let count) = tree[0].kind {
            #expect(count == 1)
        } else {
            Issue.record("Expected compacted folder node")
        }

        #expect(tree[1].name == "Sources/MboxCore")
        if case .folder(let count) = tree[1].kind {
            #expect(count == 2)
        } else {
            Issue.record("Expected compacted Sources/MboxCore folder")
        }
        #expect(tree[1].children.map(\.name) == ["MailboxSource.swift", "Maildir.swift"])

        #expect(tree[2].name == "README.md")
        if case .file(let item) = tree[2].kind {
            #expect(item.path == "README.md")
        } else {
            Issue.record("Expected root file node")
        }
    }

    @Test("Flatten respects collapsed folders")
    func flattenRespectsCollapsed() {
        let files = [
            FileChange(status: "M", path: "Sources/A/One.swift"),
            FileChange(status: "M", path: "Sources/B/Two.swift"),
            FileChange(status: "M", path: "README.md"),
        ]

        let tree = FileChangeTree.build(from: files, id: \.id, path: \.path)
        let expanded = FileChangeTree.flatten(tree, collapsedFolders: [])
        #expect(expanded.map(\.node.name) == ["Sources", "A", "One.swift", "B", "Two.swift", "README.md"])
        #expect(expanded.map(\.depth) == [0, 1, 2, 1, 2, 0])

        let collapsed = FileChangeTree.flatten(tree, collapsedFolders: ["Sources/A"])
        #expect(collapsed.map(\.node.name) == ["Sources", "A", "B", "Two.swift", "README.md"])

        let collapsedRoot = FileChangeTree.flatten(tree, collapsedFolders: ["Sources"])
        #expect(collapsedRoot.map(\.node.name) == ["Sources", "README.md"])
    }
}
