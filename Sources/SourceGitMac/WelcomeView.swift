import AppKit
import GitCore
import SwiftUI

struct WelcomeView: View {
    let entries: [RepositoryEntry]
    let onOpenRepository: (RepositoryEntry) -> Void
    let onPickRepository: () -> Void
    let onClone: () -> Void
    let onRemove: (RepositoryEntry) -> Void

    @State private var selectedID: RepositoryEntry.ID?
    @State private var searchText = ""

    private var filteredEntries: [RepositoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.path.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("No Repositories", systemImage: "externaldrive")
                } actions: {
                    HStack(spacing: Space.md) {
                        Button("Open Repository…", action: onPickRepository)
                            .buttonStyle(.borderedProminent)
                        Button("Clone Repository…", action: onClone)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        TextField("Filter repositories…", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                        Button("Clone Repository…", action: onClone)
                        Button("Open Repository…", action: onPickRepository)
                            .buttonStyle(.borderedProminent)
                    }
                    .gridProbe("toolbar", area: "welcome")

                    List(filteredEntries, selection: $selectedID) { entry in
                        let exists = entry.exists
                        HStack(spacing: Space.md) {
                            Image(systemName: exists ? "folder.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(exists ? Palette.accent : SemanticColor.warning)
                                .frame(width: Layout.welcomeIconWidth)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .fontWeight(.medium)
                                    .foregroundStyle(exists ? .primary : .secondary)
                                    .lineLimit(1)
                                HStack(spacing: Space.sm) {
                                    Text(abbreviatingHome(entry.path))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if !exists {
                                        Text("Folder not found")
                                            .font(.caption)
                                            .foregroundStyle(SemanticColor.warning)
                                    }
                                }
                            }
                            .help(entry.path)

                            Spacer()

                            if !exists {
                                Button("Remove from List") {
                                    onRemove(entry)
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, Space.xs)
                        .contentShape(Rectangle())
                        .opacity(exists ? 1.0 : 0.7)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(exists ? "\(entry.name), \(entry.path)" : "\(entry.name), \(entry.path), Folder not found")
                        .simultaneousGesture(
                            TapGesture().onEnded {
                                selectedID = entry.id
                                if exists {
                                    onOpenRepository(entry)
                                }
                            }
                        )
                        .contextMenu {
                            if exists {
                                Button("Open Repository…") {
                                    onOpenRepository(entry)
                                }
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                }
                                Divider()
                            }
                            Button("Remove from List", role: .destructive) {
                                onRemove(entry)
                            }
                        }
                    }
                    .listStyle(.inset)
                    .gridProbe("list", area: "welcome")
                    .onKeyPress(.return) {
                        if let id = selectedID,
                           let entry = filteredEntries.first(where: { $0.id == id }),
                           entry.exists {
                            onOpenRepository(entry)
                            return .handled
                        }
                        return .ignored
                    }
                }
                .padding(Space.margin)
                .frame(maxWidth: Layout.welcomeMaxWidth, maxHeight: .infinity)
                .gridArea("welcome", inset: Space.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("SourceGit")
        .noInitialFocus()
    }

    private func abbreviatingHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
