import AppKit
import GitCore
import SwiftUI

struct WelcomeView: View {
    let entries: [RepositoryEntry]
    let onOpenRepository: (RepositoryEntry) -> Void
    let onPickRepository: () -> Void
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
                    HStack(spacing: 12) {
                        Button("Open Repository…", action: onPickRepository)
                            .buttonStyle(.borderedProminent)
                        Button("Clone Repository…") {}
                            .disabled(true)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    HStack {
                        TextField("Filter repositories…", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                        Button("Open Repository…", action: onPickRepository)
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    List(filteredEntries, selection: $selectedID) { entry in
                        let exists = entry.exists
                        HStack(spacing: 10) {
                            Image(systemName: exists ? "folder.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(exists ? Color.accentColor : Color.secondary)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .fontWeight(.medium)
                                    .foregroundStyle(exists ? .primary : .secondary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(abbreviatingHome(entry.path))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if !exists {
                                        Text("Folder not found")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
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
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .opacity(exists ? 1.0 : 0.65)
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
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("SourceGit")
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
