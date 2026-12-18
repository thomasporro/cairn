import GitCore
import SwiftUI

/// Author and commit per line of a file at a revision (C# `Views/Blame.axaml`).
/// Clicking a commit closes the sheet and selects that commit in History.
struct BlameSheet: View {
    @Bindable var model: RepoModel
    let path: String
    let revision: String
    let onDismiss: () -> Void

    @State private var data: BlameData?
    @State private var ignoreWhitespace = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                title: path,
                subtitle: "Blame at \(String(revision.prefix(10)))",
                symbol: "person.text.rectangle.fill"
            ) {
                HStack(spacing: Space.md) {
                    Toggle("Ignore Whitespace", isOn: $ignoreWhitespace)
                        .toggleStyle(.checkbox)
                    Button("Done", action: onDismiss)
                        .zoomedButtonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(Space.margin)
            .gridProbe("blameHeader", area: "blameSheet")
            Divider()
            content
        }
        .frame(width: Layout.blameSheetWidth, height: Layout.blameSheetHeight)
        .gridArea("blameSheet", inset: 0)
        .task(id: ignoreWhitespace) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage {
            ContentUnavailableView("Blame Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                .zoomedEmptyState()
        } else if let data, data.isBinary {
            ContentUnavailableView("Binary File", systemImage: "doc", description: Text("Blame is not available for binary files."))
                .zoomedEmptyState()
        } else if let data {
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(data.lines) { line in
                        row(line)
                    }
                }
                .padding(.vertical, Space.xs)
            }
            .defaultScrollAnchor(.topLeading)
            .background(Surface.editor)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ line: BlameLine) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                if line.isFirstInGroup {
                    Button(line.sha) { open(line.sha) }
                        .buttonStyle(.link)
                        .font(.scaled(.callout).monospaced())
                        .help("Show commit \(line.sha) in History")
                    Text(line.author.trimmingCharacters(in: .whitespaces))
                        .lineLimit(1)
                    Spacer(minLength: Space.xs)
                    Text(line.date, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.scaled(.callout))
            .padding(.horizontal, Space.sm)
            .frame(width: Layout.blameGutterWidth, alignment: .leading)
            .overlay(alignment: .top) {
                if line.isFirstInGroup && line.id > 1 { Surface.hairline.frame(height: 1) }
            }
            Text("\(line.id)")
                .foregroundStyle(.secondary)
                .frame(width: Layout.blameLineNumberWidth, alignment: .trailing)
                .padding(.trailing, Space.sm)
            Text(line.content.isEmpty ? " " : line.content)
                .fixedSize()
        }
        .font(.scaled(.body).monospaced())
        .frame(height: Layout.blameRowHeight)
    }

    private func open(_ sha: String) {
        onDismiss()
        model.sidebarSelection = .allBranches
        model.selectCommit(sha: sha)
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            let loaded = try await Blame.load(file: path, revision: revision, ignoreWhitespace: ignoreWhitespace, in: url)
            guard !Task.isCancelled else { return }
            data = loaded
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
        }
    }
}
