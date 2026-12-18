import GitCore
import SwiftUI

/// Every commit that touched a file or folder, with the diff at each
/// (C# `Views/FileHistories.axaml`, `Views/DirHistories.axaml`).
struct FileHistorySheet: View {
    @Bindable var model: RepoModel
    let path: String
    let isDirectory: Bool
    let onDismiss: () -> Void

    @State private var versions: [FileVersion]?
    @State private var selected: FileVersion.ID?
    @State private var folderFiles: [FileChange] = []
    @State private var selectedFolderFile: FileChange.ID?
    @State private var errorMessage: String?

    private var version: FileVersion? { versions?.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: isDirectory ? "Folder History" : "File History",
                subtitle: path,
                symbol: isDirectory ? "folder.fill" : "clock.arrow.circlepath"
            ) {
                Button("Done", action: onDismiss)
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Space.margin)
            .gridProbe("fileHistoryHeader", area: "fileHistorySheet")
            Divider()
            HSplitView {
                versionList
                    .frame(minWidth: Layout.fileHistoryListMin, idealWidth: Layout.fileHistoryListIdeal, maxWidth: Layout.fileHistoryListMax)
                detail
                    .frame(minWidth: Layout.detailMin, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: Layout.blameSheetWidth, height: Layout.blameSheetHeight)
        .gridArea("fileHistorySheet", inset: 0)
        .task { await load() }
        .task(id: selected) { await loadFolderFiles() }
    }

    @ViewBuilder
    private var versionList: some View {
        if let errorMessage {
            ContentUnavailableView("History Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                .zoomedEmptyState()
        } else if let versions {
            List(versions, selection: $selected) { v in Group {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        if let status = v.change?.status, !isDirectory {
                            Text(status)
                                .font(.scaled(.caption).monospaced().bold())
                                .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                                .background(SemanticColor.badgeFill(for: SemanticColor.forStatus(status)),
                                            in: RoundedRectangle(cornerRadius: Radius.badge))
                                .foregroundStyle(SemanticColor.forStatus(status))
                        }
                        Text(v.commit.subject).lineLimit(1)
                    }
                    HStack(spacing: Space.sm) {
                        Text(String(v.commit.sha.prefix(10))).font(.scaled(.caption).monospaced())
                        Text(v.commit.author).lineLimit(1)
                        Spacer()
                        Text(v.commit.date, format: .dateTime.year().month(.twoDigits).day(.twoDigits))
                    }
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.xs)
                .tag(v.id)
                .contextMenu {
                    Button("Show in History") {
                        onDismiss()
                        model.sidebarSelection = .allBranches
                        model.selectCommit(sha: v.commit.sha)
                    }
                }
            }.zoomedListRows() }
            .listStyle(.inset)
            .overlay {
                if versions.isEmpty { ContentUnavailableView("No History", systemImage: "clock").zoomedEmptyState() }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let version {
            if isDirectory {
                VSplitView {
                    List(folderFiles, selection: $selectedFolderFile) { f in Group {
                        Text(f.path).lineLimit(1).truncationMode(.middle).help(f.path).tag(f.id)
                    }.zoomedListRows() }
                    .listStyle(.inset)
                    .frame(minHeight: Layout.commitFilesMinHeight, idealHeight: Layout.commitFilesIdealHeight)
                    DiffView(target: folderFiles.first { $0.id == selectedFolderFile }.map { .commit(version.commit, $0) },
                             repoURL: model.url, sideBySide: $model.diffSideBySide)
                        .frame(minHeight: Layout.commitDiffMinHeight)
                }
            } else {
                DiffView(target: version.change.map { .commit(version.commit, $0) },
                         repoURL: model.url, sideBySide: $model.diffSideBySide)
            }
        } else {
            ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                .zoomedEmptyState()
        }
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            let loaded = try await FileHistory.load(path: path, isDirectory: isDirectory, in: url)
            versions = loaded
            selected = loaded.first?.id
        } catch {
            errorMessage = "\(error)"
        }
    }

    private func loadFolderFiles() async {
        guard isDirectory, let url = model.url, let version else { return }
        let prefix = path.hasSuffix("/") ? path : path + "/"
        let out = (try? await Git.run(Diff.args(for: version.commit), in: url)) ?? ""
        guard !Task.isCancelled else { return }
        folderFiles = Diff.parse(out).filter { $0.path.hasPrefix(prefix) }
        selectedFolderFile = folderFiles.first?.id
    }
}
