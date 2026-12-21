import GitCore
import SwiftUI

struct StashesView: View {
    @Bindable var model: RepoModel
    @FocusState private var filterFocused: Bool
    @State private var selectedForDeletion: Set<Stash.ID> = []
    @State private var confirmsBulkDrop = false

    /// Without those the filter hides or that are gone: no command may touch what is not shown.
    private var chosenStashes: [Stash] {
        model.visibleStashes.filter { selectedForDeletion.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .gridProbe("stashesHeader", area: "stashes")

            if model.stashes.isEmpty {
                ContentUnavailableView(
                    "No Stashes",
                    systemImage: "tray",
                    description: Text("Stash local changes from the toolbar or Repository menu to save work in progress.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gridProbe("stashesEmpty", area: "stashes")
            } else {
                VSplitView {
                    stashListSection
                        .frame(minHeight: Layout.sectionListMinHeight)

                    changedFilesSection
                        .frame(minHeight: Layout.sectionListMinHeight)
                }
                .gridProbe("stashesSplit", area: "stashes")
            }
        }
        .gridArea("stashes", inset: 0)
        .task(id: model.selectedStash) {
            await model.loadStashChanges()
        }
    }

    private var headerBar: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                TextField("Filter stashes", text: $model.stashSearchFilter)
                    .textFieldStyle(.plain)
                    .font(.scaled(.callout))
                    .focused($filterFocused)
                    .onChange(of: model.focusStashesFilterToken) { _, _ in
                        filterFocused = true
                    }
                    .onExitCommand {
                        if !model.stashSearchFilter.isEmpty {
                            model.stashSearchFilter = ""
                        } else {
                            filterFocused = false
                        }
                    }
                if !model.stashSearchFilter.isEmpty {
                    Button {
                        model.stashSearchFilter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.scaled(.caption))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear filter")
                    .accessibilityLabel("Clear stash filter")
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).stroke(Surface.hairline, lineWidth: 1))

            Button(role: .destructive) {
                model.activeSheet = .clearStashes
            } label: {
                Label("Clear All…", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.stashes.isEmpty)
            .help("Remove all stashes")

            if chosenStashes.count > 1 {
                Button("Delete \(chosenStashes.count)…", role: .destructive) {
                    confirmsBulkDrop = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(SemanticColor.error)
                .help("Delete selected stashes")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var stashListSection: some View {
        Group {
            if model.visibleStashes.isEmpty {
                ContentUnavailableView.search(text: model.stashSearchFilter)
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visibleStashes, selection: $selectedForDeletion) { stash in Group {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Text(stash.subject.isEmpty ? stash.name : stash.subject)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            HStack(spacing: Space.xs) {
                                    Button("Apply…") {
                                        model.activeSheet = .applyStash(stash)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Apply stash")

                                    Button("Pop") {
                                        Task { await model.popStash(stash) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Apply and drop stash")

                                    Button("Drop…") {
                                        model.activeSheet = .dropStash(stash)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .foregroundStyle(SemanticColor.error)
                                    .help("Drop stash")
                                }
                            .fixedSize()
                            .opacity(selectedForDeletion.count == 1 && selectedForDeletion.contains(stash.id) ? 1 : 0)
                            .allowsHitTesting(selectedForDeletion.count == 1 && selectedForDeletion.contains(stash.id))
                            Text(stash.name)
                                .font(.scaled(.caption2).monospaced())
                                .fixedSize()
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: Space.sm) {
                            Text(stash.date, format: .dateTime.day().month().year().hour().minute())
                                .font(.scaled(.caption))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, Space.xs)
                    .tag(stash.id)
                    .contextMenu {
                        Button("Apply…") {
                            model.activeSheet = .applyStash(stash)
                        }
                        Button("Pop") {
                            Task { await model.popStash(stash) }
                        }
                        Button("New Branch…") {
                            model.activeSheet = .branchFromStash(stash)
                        }
                        Divider()
                        // shortcut: tracked changes only (`stash^..stash`); untracked files in `stash^3` are left out.
                        Button("Save as Patch…") {
                            model.saveRevisionDiffAsPatch(paths: [], start: "\(stash.sha)^", end: stash.sha)
                        }
                        Button("Copy Message") {
                            model.copyToPasteboard(stash.subject.isEmpty ? stash.name : stash.subject)
                        }
                        Divider()
                        Button("Drop…", role: .destructive) {
                            model.activeSheet = .dropStash(stash)
                        }
                    }
                }.zoomedListRows() }
                .listStyle(.inset)
                .onChange(of: model.selectedStash, initial: true) { _, shown in
                    // The stash whose files show is the selected row, also before the first click.
                    if let shown, !selectedForDeletion.contains(shown) { selectedForDeletion = [shown] }
                }
                .onChange(of: selectedForDeletion) { _, selection in
                    if let primary = model.visibleStashes.first(where: { selection.contains($0.id) }) {
                        model.selectedStash = primary.id
                    }
                }
                .confirmationDialog(
                    "Delete \(chosenStashes.count) Stashes?",
                    isPresented: $confirmsBulkDrop,
                    titleVisibility: .visible
                ) {
                    Button("Delete \(chosenStashes.count) Stashes", role: .destructive) {
                        Task { await deleteSelectedStashes() }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This permanently removes the selected stashes. This can’t be undone.")
                }
            }
        }
    }

    private func deleteSelectedStashes() async {
        guard let url = model.url else { return }
        let targets = chosenStashes
        do {
            try await model.withWatcherSuspended {
                try await StashCommand.drop(targets, in: url)
            }
            selectedForDeletion = []
            await model.reload()
        } catch {
            model.showFailure("Couldn’t Delete Stashes", error)
        }
    }

    private var changedFilesSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text("Changed Files")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(.secondary)
                if !model.stashChanges.isEmpty {
                    Text("(\(model.stashChanges.count))")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            if model.selectedStash == nil {
                ContentUnavailableView("Select a Stash", systemImage: "tray")
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.stashChanges.isEmpty {
                ContentUnavailableView("No Changed Files", systemImage: "doc")
                    .zoomedEmptyState()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.stashChanges, selection: $model.selectedStashChange) { item in Group {
                    HStack(spacing: Space.sm) {
                        let badgeColor = statusColor(for: item)
                        Text(item.isUntracked ? "?" : String(item.file.status.prefix(1)))
                            .font(.scaled(.caption2).monospaced().weight(.bold))
                            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                            .foregroundStyle(badgeColor)
                            .background(SemanticColor.badgeFill(for: badgeColor), in: RoundedRectangle(cornerRadius: Radius.xs))

                        Text(item.file.path)
                            .font(.scaled(.callout))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.file.path)
                    }
                    .tag(item.id)
                    .contextMenu {
                        if model.fileExistsOnDisk(item.file.path) {
                            Button("Open File") { model.openFile(item.file.path) }
                            Button("Show in Finder") { model.revealFile(item.file.path) }
                            Divider()
                        }
                        if let stash = model.stashes.first(where: { $0.id == model.selectedStash }), item.file.status != "D" {
                            Button("Restore This File…") {
                                Task { await model.restoreFile(item.file.path, from: stash, untracked: item.isUntracked) }
                            }
                            Divider()
                        }
                        Button("Copy Relative Path") { model.copyToPasteboard(item.file.path) }
                        if let full = model.fileURL(for: item.file.path) {
                            Button("Copy Full Path") { model.copyToPasteboard(full.path) }
                        }
                    }
                }.zoomedListRows() }
                .listStyle(.inset)
            }
        }
    }

    private func statusColor(for item: StashFileChange) -> Color {
        if item.isUntracked { return SemanticColor.untracked }
        switch item.file.status.prefix(1) {
        case "A": return SemanticColor.added
        case "D": return SemanticColor.deleted
        case "M": return SemanticColor.modified
        case "R": return SemanticColor.renamed
        default: return .secondary
        }
    }
}
