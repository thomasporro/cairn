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
    @State private var selection: Set<FileVersion.ID> = []
    /// Compare the newer selected version to the older one, not the other way round.
    @State private var swapped = false
    @State private var folderFiles: [FileChange] = []
    @State private var selectedFolderFile: FileChange.ID?
    @State private var errorMessage: String?

    /// Newest first, like the list.
    private var selectedVersions: [FileVersion] { versions?.filter { selection.contains($0.id) } ?? [] }
    private var version: FileVersion? { selectedVersions.count == 1 ? selectedVersions[0] : nil }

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
        .task(id: version?.id) { await loadFolderFiles() }
        .onChange(of: selection) { _, _ in swapped = false }
    }

    @ViewBuilder
    private var versionList: some View {
        if let errorMessage {
            ContentUnavailableView("History Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                .zoomedEmptyState()
        } else if let versions {
            List(versions, selection: $selection) { v in Group {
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
                DiffView(target: FileHistory.diffTarget(for: version),
                         repoURL: model.url, sideBySide: $model.diffSideBySide)
            }
        } else if !isDirectory, selectedVersions.count == 2 {
            let older = selectedVersions[1], newer = selectedVersions[0]
            compare(from: swapped ? newer : older, to: swapped ? older : newer)
        } else if selectedVersions.count > 1 {
            ContentUnavailableView("\(selectedVersions.count) Commits Selected", systemImage: "doc.on.doc",
                                   description: Text(isDirectory ? "Select one commit to see its changes."
                                                                 : "Select one commit to see its changes, or two to compare them."))
                .zoomedEmptyState()
        } else {
            ContentUnavailableView("No Commit Selected", systemImage: "doc.text")
                .zoomedEmptyState()
        }
    }

    /// The file from one selected version to the other (C# `FileHistoriesCompareRevisions`).
    private func compare(from start: FileVersion, to end: FileVersion) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(String(start.commit.sha.prefix(10))).help(start.commit.subject)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("to")
                Text(String(end.commit.sha.prefix(10))).help(end.commit.subject)
                Spacer()
                Button("Swap", systemImage: "arrow.left.arrow.right") { swapped.toggle() }
                    .help("Compare the other way round")
            }
            .font(.scaled(.caption).monospaced())
            .padding(.horizontal, Space.margin)
            .padding(.vertical, Space.sm)
            Divider()
            DiffView(target: FileHistory.diffTarget(from: start, to: end),
                     repoURL: model.url, sideBySide: $model.diffSideBySide)
        }
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            let loaded = try await FileHistory.load(path: path, isDirectory: isDirectory, in: url)
            versions = loaded
            selection = Set(loaded.prefix(Snapshot.fileHistoryComparesTwo ? 2 : 1).map(\.id))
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
