import AppKit
import GitCore
import SwiftUI
import UniformTypeIdentifiers

/// "Files" tab of commit details: the commit's file tree and a preview of the selected file as it was
/// (C# `Views/RevisionFiles.axaml`).
struct RevisionFilesView: View {
    @Bindable var model: RepoModel
    let revision: String

    @State private var tree: [RevisionTreeNode]?
    @State private var errorMessage: String?

    private var selectedNode: RevisionTreeNode? {
        guard let selectedPath = model.selectedRevisionFile, let tree else { return nil }
        return Self.find(selectedPath, in: tree)
    }

    var body: some View {
        VSplitView {
            treeList
                .frame(minHeight: Layout.commitFilesMinHeight, idealHeight: Layout.commitFilesIdealHeight)
            Group {
                if let node = selectedNode, node.kind != .tree {
                    RevisionFilePreview(model: model, revision: revision, node: node)
                        .id(node.path)
                } else {
                    ContentUnavailableView("No File Selected", systemImage: "doc")
                }
            }
            .frame(minHeight: Layout.commitDiffMinHeight, maxHeight: .infinity)
        }
        .task(id: revision) { await load() }
    }

    @ViewBuilder
    private var treeList: some View {
        if let errorMessage {
            ContentUnavailableView("Files Unavailable", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
        } else if let tree {
            List(tree, children: \.children, selection: $model.selectedRevisionFile) { node in
                Label(node.name, systemImage: icon(for: node))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(node.path)
                    .tag(node.id)
                    .contextMenu {
                        if node.kind == .blob {
                            Button("Save As…") { RevisionFilePreview.saveAs(model: model, revision: revision, path: node.path) }
                            Button("File History") { model.activeSheet = .fileHistory(path: node.path, isDirectory: false) }
                            Button("Blame") { model.activeSheet = .blame(path: node.path, revision: revision) }
                        } else if node.kind == .tree {
                            Button("Folder History") { model.activeSheet = .fileHistory(path: node.path, isDirectory: true) }
                        }
                    }
            }
            .listStyle(.inset)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func icon(for node: RevisionTreeNode) -> String {
        switch node.kind {
        case .tree: "folder"
        case .commit: "shippingbox"
        case .blob: RevisionFilePreview.isImage(node.path) ? "photo" : "doc.text"
        }
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            tree = try await RevisionFiles.tree(revision: revision, in: url)
            errorMessage = nil
        } catch {
            errorMessage = "\(error)"
        }
    }

    static func find(_ path: String, in nodes: [RevisionTreeNode]) -> RevisionTreeNode? {
        for node in nodes {
            if node.path == path { return node }
            if let children = node.children, path.hasPrefix(node.path + "/"),
               let hit = find(path, in: children) { return hit }
        }
        return nil
    }
}

/// Text (highlighted), image, binary size, or submodule commit for one file at a revision.
struct RevisionFilePreview: View {
    var model: RepoModel
    let revision: String
    let node: RevisionTreeNode

    private enum Content {
        case text(AttributedString)
        case image(NSImage, bytes: Int)
        case binary(bytes: Int)
        case submodule
    }

    @State private var content: Content?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(node.path).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(node.path)
                Spacer()
                if node.kind == .blob {
                    Button("Save As…") { Self.saveAs(model: model, revision: revision, path: node.path) }
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            body(for: content)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Surface.editor)
        }
        .task { await load() }
    }

    @ViewBuilder
    private func body(for content: Content?) -> some View {
        switch content {
        case .text(let text):
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(Space.md)
            }
            .defaultScrollAnchor(.topLeading)
        case .image(let image, let bytes):
            VStack(spacing: Space.sm) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                Text("\(Int(image.size.width)) × \(Int(image.size.height)) · \(Self.format(bytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(Space.lg)
        case .binary(let bytes):
            ContentUnavailableView("Binary File", systemImage: "doc.zipper", description: Text(Self.format(bytes)))
        case .submodule:
            ContentUnavailableView("Submodule", systemImage: "shippingbox", description: Text("Commit of a submodule at this revision."))
        case nil:
            if let errorMessage {
                ContentUnavailableView("Preview Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else {
                ProgressView()
            }
        }
    }

    private func load() async {
        guard let url = model.url else { return }
        if node.kind == .commit {
            content = .submodule
            return
        }
        do {
            let data = try await RevisionFiles.data(revision: revision, path: node.path, in: url)
            if Self.isImage(node.path), let image = NSImage(data: data) {
                content = .image(image, bytes: data.count)
            } else if RevisionFiles.isBinary(data) {
                content = .binary(bytes: data.count)
            } else {
                let ext = (node.path as NSString).pathExtension
                content = .text(SyntaxHighlighter.highlight(String(decoding: data, as: UTF8.self), fileExtension: ext))
            }
        } catch {
            errorMessage = "\(error)"
        }
    }

    static func isImage(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        return UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
    }

    nonisolated static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    @MainActor
    static func saveAs(model: RepoModel, revision: String, path: String) {
        guard let url = model.url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await RevisionFiles.save(revision: revision, path: path, to: destination, in: url)
            } catch {
                model.error = "\(error)"
            }
        }
    }
}
