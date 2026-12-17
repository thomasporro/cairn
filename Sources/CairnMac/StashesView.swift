import GitCore
import SwiftUI

struct StashesView: View {
    @Bindable var model: RepoModel
    @FocusState private var filterFocused: Bool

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
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Filter stashes", text: $model.stashSearchFilter)
                    .textFieldStyle(.plain)
                    .font(.callout)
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
                            .font(.caption)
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

            Button("Clear All…", role: .destructive) {
                model.activeSheet = .clearStashes
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(model.stashes.isEmpty)
            .help("Remove all stashes")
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visibleStashes, selection: $model.selectedStash) { stash in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Text(stash.subject.isEmpty ? stash.name : stash.subject)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Text(stash.name)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: Space.sm) {
                            Text(stash.date, format: .dateTime.day().month().year().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if model.selectedStash == stash.id {
                                HStack(spacing: Space.xs) {
                                    Button("Apply…") {
                                        model.activeSheet = .applyStash(stash)
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.mini)
                                    .help("Apply stash")

                                    Button("Pop") {
                                        Task { await model.popStash(stash) }
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.mini)
                                    .help("Apply and drop stash")

                                    Button("Drop…") {
                                        model.activeSheet = .dropStash(stash)
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.mini)
                                    .foregroundStyle(SemanticColor.error)
                                    .help("Drop stash")
                                }
                            }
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
                        Button("Create Branch…") {
                            model.activeSheet = .branchFromStash(stash)
                        }
                        Divider()
                        Button("Copy Message") {
                            model.copyToPasteboard(stash.subject.isEmpty ? stash.name : stash.subject)
                        }
                        Divider()
                        Button("Drop…", role: .destructive) {
                            model.activeSheet = .dropStash(stash)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var changedFilesSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text("Changed Files")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !model.stashChanges.isEmpty {
                    Text("(\(model.stashChanges.count))")
                        .font(.caption.monospacedDigit())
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.stashChanges.isEmpty {
                ContentUnavailableView("No Changed Files", systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.stashChanges, selection: $model.selectedStashChange) { item in
                    HStack(spacing: Space.sm) {
                        let badgeColor = statusColor(for: item)
                        Text(item.isUntracked ? "?" : String(item.file.status.prefix(1)))
                            .font(.caption2.monospaced().weight(.bold))
                            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                            .foregroundStyle(badgeColor)
                            .background(SemanticColor.badgeFill(for: badgeColor), in: RoundedRectangle(cornerRadius: Radius.xs))

                        Text(item.file.path)
                            .font(.callout)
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
                        Button("Copy Relative Path") { model.copyToPasteboard(item.file.path) }
                        if let full = model.fileURL(for: item.file.path) {
                            Button("Copy Full Path") { model.copyToPasteboard(full.path) }
                        }
                    }
                }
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
