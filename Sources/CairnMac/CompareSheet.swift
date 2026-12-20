import GitCore
import SwiftUI

/// Changes between two revisions, or a revision and the working tree (C# `Views/RevisionCompare.axaml`).
/// An empty revision stands for the working tree.
struct CompareSheet: View {
    @Bindable var model: RepoModel
    @State var start: String
    @State var end: String
    let onDismiss: () -> Void

    @State private var files: [FileChange]?
    @State private var selectedFile: FileChange.ID?
    @State private var errorMessage: String?
    @State private var filterText = ""

    private var filteredFiles: [FileChange] {
        SearchFilters.filterFileChanges(files ?? [], query: filterText)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.md) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: Zoom.pt(16), weight: .semibold))
                    .foregroundStyle(SheetTone.neutral.tint)
                    .frame(width: Layout.sheetIconBadgeSize, height: Layout.sheetIconBadgeSize)
                    .glassEffect(.regular.tint(SheetTone.neutral.glassTint), in: .circle)

                revisionLabel(start)
                Button("Swap", systemImage: "arrow.left.arrow.right") { swap(&start, &end) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.secondaryGlass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .help("Swap the compare direction")
                revisionLabel(end)
                Spacer()
                if let files {
                    Text("\(files.count) \(files.count == 1 ? "file" : "files")")
                        .font(.scaled(.callout).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("Done", action: onDismiss)
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Space.margin)
            .gridProbe("compareHeader", area: "compareSheet")
            Divider()
            HSplitView {
                fileList
                    .frame(minWidth: Layout.fileHistoryListMin, idealWidth: Layout.fileHistoryListIdeal, maxWidth: Layout.fileHistoryListMax)
                DiffView(target: files?.first { $0.id == selectedFile }.map { .revisions(base: start, target: end, file: $0) },
                         repoURL: model.url, sideBySide: $model.diffSideBySide)
                    .frame(minWidth: Layout.detailMin, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: Layout.blameSheetWidth, height: Layout.blameSheetHeight)
        .gridArea("compareSheet", inset: 0)
        .task(id: "\(start)…\(end)") { await load() }
    }

    private func revisionLabel(_ revision: String) -> some View {
        let commit = model.commits.first { $0.id == revision }
        return HStack(spacing: Space.xs) {
            Image(systemName: revision.isEmpty ? "pencil.and.list.clipboard" : "smallcircle.filled.circle")
                .foregroundStyle(.secondary)
            if revision.isEmpty {
                Text("Working Tree").font(.scaled(.headline))
            } else {
                Text(String(revision.prefix(10))).font(.scaled(.headline).monospaced())
                if let commit {
                    Text(commit.subject).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
        }
        .frame(maxWidth: Layout.compareRevisionMaxWidth, alignment: .leading)
        .help(commit?.subject ?? (revision.isEmpty ? "Working Tree" : revision))
    }

    @ViewBuilder
    private var fileList: some View {
        if let errorMessage {
            ContentUnavailableView("Compare Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                .zoomedEmptyState()
        } else if let files {
            let visible = filteredFiles
            VStack(spacing: 0) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "magnifyingglass")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                    TextField("Filter changed files…", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.scaled(.callout))
                        .accessibilityLabel("Filter changed files")
                        .onExitCommand { filterText = "" }
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.scaled(.caption))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear file filter")
                        .accessibilityLabel("Clear file filter")
                    }
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(.bar)
                Divider()

                List(visible, selection: $selectedFile) { f in Group {
                    HStack(spacing: Space.sm) {
                        Text(f.status)
                            .font(.scaled(.caption).monospaced().bold())
                            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                            .background(SemanticColor.badgeFill(for: SemanticColor.forStatus(f.status)),
                                        in: RoundedRectangle(cornerRadius: Radius.badge))
                            .foregroundStyle(SemanticColor.forStatus(f.status))
                        Text(f.path).lineLimit(1).truncationMode(.middle).help(f.path)
                    }
                    .tag(f.id)
                    .contextMenu { fileMenu(f) }
                }.zoomedListRows() }
                .listStyle(.inset)
                .overlay {
                    if files.isEmpty {
                        ContentUnavailableView("No Changes", systemImage: "equal")
                            .zoomedEmptyState()
                    } else if visible.isEmpty {
                        ContentUnavailableView.search(text: filterText)
                            .zoomedEmptyState()
                    }
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func fileMenu(_ f: FileChange) -> some View {
        if model.fileExistsOnDisk(f.path) {
            Button("Open File") { model.openFile(f.path) }
            Button("Show in Finder") { model.revealFile(f.path) }
            Divider()
        }
        // C# `ChangeCM.ResetFileTo`: the working tree gets the file as it is on the right side.
        Button("Reset File to \(revisionTitle(end))") {
            Task {
                await model.checkoutFile(f.path, at: end)
                files = nil
                await load()
            }
        }
        .disabled(end.isEmpty || start.isEmpty || f.status == "D")
        Button("Save as Patch…") {
            model.saveRevisionDiffAsPatch(paths: [f.path], start: start, end: end)
        }
        Divider()
        Button("Copy Relative Path") { model.copyToPasteboard(f.path) }
        if let full = model.fileURL(for: f.path) {
            Button("Copy Full Path") { model.copyToPasteboard(full.path) }
        }
    }

    private func revisionTitle(_ revision: String) -> String {
        revision.count == 40 ? String(revision.prefix(10)) : revision
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            let loaded = try await CompareRevisions.load(start: start, end: end, in: url)
            guard !Task.isCancelled else { return }
            errorMessage = nil
            files = loaded
            if selectedFile == nil || !loaded.contains(where: { $0.id == selectedFile }) {
                selectedFile = loaded.first?.id
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
        }
    }
}
