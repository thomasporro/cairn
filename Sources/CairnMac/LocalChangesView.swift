import GitCore
import SwiftUI

struct LocalChangesView: View {
    @Bindable var model: RepoModel

    enum FocusList {
        case filter
        case unstaged
        case staged
        case commitMessage
    }

    @FocusState private var focusedList: FocusList?

    private var isFiltering: Bool {
        !model.localChangesFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredUnstaged: [LocalChange] {
        SearchFilters.filterLocalChanges(model.unstaged, query: model.localChangesFilter)
    }

    private var filteredStaged: [LocalChange] {
        SearchFilters.filterLocalChanges(model.staged, query: model.localChangesFilter)
    }
    @State private var isTargetingUnstaged = false
    @State private var isTargetingStaged = false
    @AppStorage("localChangesViewMode") private var changesViewMode: FileChangeViewMode = .list
    @State private var collapsedUnstagedFolders: Set<String> = []
    @State private var collapsedStagedFolders: Set<String> = []
    /// The last tree of each list: building it for thousands of files took tens of ms on every redraw.
    @State private var trees = TreeCache()

    var body: some View {
        VStack(spacing: 0) {
            if let inProgress = model.inProgressState {
                // Buttons move under the text in a narrow column, instead of squeezing it to a word per line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.md) {
                        inProgressText(inProgress)
                        Spacer(minLength: Space.sm)
                        inProgressButtons(inProgress)
                    }
                    VStack(alignment: .leading, spacing: Space.md) {
                        inProgressText(inProgress)
                        inProgressButtons(inProgress)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .padding(Space.md)
                .background(Surface.warningFill)
                .overlay(alignment: .bottom) { Divider() }
            } else if let stash = model.stashConflict {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.md) {
                        stashConflictText(stash)
                        Spacer(minLength: Space.sm)
                        stashConflictButtons
                    }
                    VStack(alignment: .leading, spacing: Space.md) {
                        stashConflictText(stash)
                        stashConflictButtons
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .padding(Space.md)
                .background(Surface.warningFill)
                .overlay(alignment: .bottom) { Divider() }
            } else if model.hasConflicts {
                warningLabel("Conflicts detected", detail: "Resolve the conflicted files before continuing.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
                    .background(Surface.warningFill)
                    .overlay(alignment: .bottom) { Divider() }
            }

            if let error = model.localChangesError {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(error)
                        .font(.scaled(.caption))
                        .lineLimit(3)
                    Spacer()
                    Button("Dismiss") { model.localChangesError = nil }
                        .zoomedButtonStyle(.borderless)
                        .controlSize(.small)
                }
                .padding(Space.sm)
                .background(Surface.errorFill)
                Divider()
            }

            if !model.hasLoadedLocalChanges {
                LoadingPlaceholder("Loading Changes…")
            } else if model.unstaged.isEmpty && model.staged.isEmpty {
                ContentUnavailableView {
                    Label("No Local Changes", systemImage: "checkmark.circle")
                } description: {
                    Text("Files you change in this repository appear here.")
                } actions: {
                    if AppSettings.shared.value.recoveryEnabled {
                        Button("Recover Lost Work…") { model.requestRecoverLostWork() }
                            .buttonStyle(.secondaryGlass)
                            .help("Get back changes you discarded in Cairn (⌥⌘Z)")
                    }
                }
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                localChangesFilterBar
                VSplitView {
                    sectionList(
                        title: "Unstaged",
                        total: model.unstaged.count,
                        changes: filteredUnstaged,
                        isStaged: false,
                        selection: Binding(
                            get: { model.selectedUnstaged },
                            set: { model.selectUnstaged($0) }
                        ),
                        focusTarget: .unstaged,
                        otherFocusTarget: .staged
                    )
                    .frame(minHeight: Layout.sectionListMinHeight)

                    sectionList(
                        title: "Staged",
                        total: model.staged.count,
                        changes: filteredStaged,
                        isStaged: true,
                        selection: Binding(
                            get: { model.selectedStaged },
                            set: { model.selectStaged($0) }
                        ),
                        focusTarget: .staged,
                        otherFocusTarget: .unstaged
                    )
                    .frame(minHeight: Layout.sectionListMinHeight)
                }
            }

            Divider()
            CommitBox(model: model, focus: $focusedList)
        }
        .onChange(of: model.focusCommitMessageToken) { _, _ in
            focusedList = .commitMessage
        }
        .onChange(of: model.focusLocalChangesFilterToken) { _, _ in
            focusedList = .filter
        }
        .confirmationDialog("No Staged Changes", isPresented: $model.showConfirmEmptyCommit) {
            if !model.unstaged.isEmpty {
                Button("Stage All and Commit") { Task { await model.commitAfterStaging(.stageAll) } }
                if !model.selectedUnstaged.isEmpty {
                    Button("Stage Selected and Commit") { Task { await model.commitAfterStaging(.stageSelected) } }
                }
            }
            Button("Create Empty Commit") { Task { await model.commitAfterStaging(.commitNothing) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((["There are no staged changes to commit."] + model.commitWarnings(autoStage: true)).joined(separator: "\n\n"))
        }
        .confirmationDialog("Clear Recent Messages?", isPresented: $model.showConfirmClearMessages) {
            Button("Clear", role: .destructive) { model.clearRecentCommitMessages() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The messages kept for this repository are removed. Your commits do not change.")
        }
        .confirmationDialog("Commit Anyway?", isPresented: $model.showConfirmCommit) {
            Button("Commit") {
                Task { await model.runPendingCommit() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.commitWarnings(autoStage: model.pendingCommit.autoStage).joined(separator: "\n\n"))
        }
    }

    private func inProgressText(_ inProgress: InProgressState) -> some View {
        warningLabel(
            "\(inProgress.operation.title) in progress",
            detail: model.hasConflicts ? "Resolve conflicts before continuing." : nil
        )
    }

    /// Git keeps a stash it could not put back cleanly: the way out while files conflict, the cleanup after.
    private func stashConflictText(_ stash: Stash) -> some View {
        Group {
            if model.hasConflicts {
                warningLabel(
                    "Stash reapplied with conflicts",
                    detail: "Resolve them, or cancel to go back to the clean branch. \(stash.name) is kept either way."
                )
            } else {
                // A close button, not a third button below: three do not fit the narrow column.
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    warningLabel(
                        "Conflicts resolved",
                        detail: "\(stash.name) is still kept. Drop it if you no longer need it.",
                        systemImage: "tray.full",
                        tint: .secondary
                    )
                    Spacer(minLength: 0)
                    Button("Keep Stash", systemImage: "xmark") { model.keepConflictStash() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.quietIcon)
                        .help("Hide this and keep the stash in the Stashes list")
                }
            }
        }
        .help(stash.subject)
    }

    private var stashConflictButtons: some View {
        HStack(spacing: Space.sm) {
            Button("Cancel Reapply…", role: .destructive) {
                Task { await model.cancelStashReapply() }
            }
            .buttonStyle(.secondaryGlass)
            .help("Put the stash’s files back as the branch has them. The stash is kept.")

            if !model.hasConflicts {
                Button("Drop Stash") {
                    Task { await model.dropConflictStash() }
                }
                .zoomedButtonStyle(.glassProminent)
                .help("Delete the stash; its changes stay in your working tree")
            }
        }
        .controlSize(.regular)
        .fixedSize()
    }

    /// The banner's icon and words, large enough to notice: until it is done, nothing else in the repository goes ahead.
    private func warningLabel(
        _ title: String,
        detail: String?,
        systemImage: String = "exclamationmark.triangle.fill",
        tint: Color = SemanticColor.warning
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: systemImage)
                .font(.scaled(.title3))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .font(.scaled(.headline))
                if let detail {
                    Text(detail)
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func inProgressButtons(_ inProgress: InProgressState) -> some View {
        HStack(spacing: Space.sm) {
            Button("Continue") {
                Task { await model.continueInProgress() }
            }
            .zoomedButtonStyle(.glassProminent)
            .disabled(model.hasConflicts)
            .help(model.hasConflicts ? "Resolve all conflicts before continuing" : "Continue \(inProgress.operation.title.lowercased())")

            if inProgress.operation.canSkip {
                Button("Skip") {
                    Task { await model.skipInProgress() }
                }
                .buttonStyle(.secondaryGlass)
            }

            Button("Abort", role: .destructive) {
                Task { await model.abortInProgress() }
            }
            .buttonStyle(.secondaryGlass)
        }
        .controlSize(.regular)
        .fixedSize()
    }

    /// The filter and the view mode act on both lists, so they sit above both.
    private var localChangesFilterBar: some View {
        HStack(spacing: Space.sm) {
            PaneFieldWell {
                TextField("Filter files…", text: $model.localChangesFilter)
                    .focused($focusedList, equals: .filter)
                    .accessibilityLabel("Filter local changes")
                    .onExitCommand {
                        if !model.localChangesFilter.isEmpty {
                            model.localChangesFilter = ""
                        } else {
                            focusedList = nil
                        }
                    }
                ClearFilterButton(text: $model.localChangesFilter)
            }
            FileChangeViewModeToggle(mode: $changesViewMode)
            Button("Recover Lost Work", systemImage: "clock.arrow.circlepath") { model.requestRecoverLostWork() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Get back changes you discarded in Cairn (⌥⌘Z)")
        }
        .paneHeader()
        .gridArea("localFilter", inset: Space.md)
    }

    @ViewBuilder
    private func sectionList(
        title: String,
        total: Int,
        changes: [LocalChange],
        isStaged: Bool,
        selection: Binding<Set<String>>,
        focusTarget: FocusList,
        otherFocusTarget: FocusList
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(title)
                    .font(.scaled(.headline))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                Text(isFiltering ? "\(changes.count) of \(total)" : "\(total)")
                    .font(.scaled(.callout).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(isFiltering ? "\(changes.count) of \(total) files" : "\(total) files")

                if (isStaged && model.isUnstaging) || (!isStaged && model.isStaging) {
                    ProgressView()
                        .controlSize(Zoom.controlSize(.small))
                }

                Spacer(minLength: 0)

                Group {
                    if isStaged {
                        Button("Unstage") { Task { await model.unstageSelected() } }
                            .disabled(model.selectedStaged.isEmpty || model.isUnstaging)
                            .help(Shortcut.stageOrUnstage.help("Unstage the selected files"))
                        Button("Unstage All") { Task { await model.unstageAll() } }
                            .disabled(model.staged.isEmpty || model.isUnstaging)
                            .keyboardShortcut(.unstageAll)
                            .help("Unstage all changes (\(Shortcut.unstageAll.keys))")
                    } else {
                        Button("Stage") { Task { await model.stageSelected() } }
                            .disabled(model.selectedUnstaged.isEmpty || model.isStaging)
                            .help(Shortcut.stageOrUnstage.help("Stage the selected files"))
                        Button("Stage All") { Task { await model.stageAll() } }
                            .disabled(model.unstaged.isEmpty || model.isStaging)
                            .keyboardShortcut(.stageAll)
                            .help("Stage all changes (\(Shortcut.stageAll.keys))")
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
            .paneHeader()
            .gridArea(isStaged ? "stagedHeader" : "unstagedHeader", inset: Space.md)

            List(selection: selection) { Group {
                if changesViewMode == .tree {
                    let collapsed: Set<String> = isFiltering ? [] : isStaged ? collapsedStagedFolders : collapsedUnstagedFolders
                    let tree = trees.tree(for: changes, isStaged: isStaged)
                    let rows = FileChangeTree.flatten(tree, collapsedFolders: collapsed)
                    let hasFolders = rows.contains { if case .folder = $0.node.kind { true } else { false } }
                    ForEach(rows) { row in
                        switch row.node.kind {
                        case .folder(let fileCount):
                            FolderTreeRow(
                                name: row.node.name,
                                path: row.node.path,
                                fileCount: fileCount,
                                depth: row.depth,
                                isExpanded: !collapsed.contains(row.node.path),
                                toggle: { toggleFolder(row.node.path, isStaged: isStaged) }
                            )
                            .listRowSeparator(.hidden)

                        case .file(let change):
                            changeRowContent(change, isStaged: isStaged, isInTree: true)
                                .padding(.leading, FileChangeTree.fileIndent(depth: row.depth, hasFolders: hasFolders))
                                .tag(change.id)
                                .listRowSeparator(.hidden)
                        }
                    }
                } else {
                    ForEach(changes) { change in
                        changeRowContent(change, isStaged: isStaged, isInTree: false)
                            .tag(change.id)
                            .listRowSeparator(.hidden)
                    }
                }
            }.zoomedListRows() }
            .listStyle(.inset)
            .overlay {
                if changes.isEmpty {
                    Text(emptyText(isStaged: isStaged, isFiltered: total > 0))
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(Space.md)
                        .allowsHitTesting(false)
                }
            }
            .focused($focusedList, equals: focusTarget)
            .onKeyPress(Shortcut.switchFileList.key) {
                focusedList = otherFocusTarget
                return .handled
            }
            .onKeyPress(Shortcut.quickLook.key) {
                guard !QuickLookController.isTextInputFocused() else { return .ignored }
                let urls = selectedFileURLs(changes: changes, selection: selection.wrappedValue)
                guard !urls.isEmpty else { return .ignored }
                QuickLookController.shared.togglePreview(urls: urls)
                return .handled
            }
            .onChange(of: selection.wrappedValue) { _, newSelection in
                guard QuickLookController.shared.isVisible else { return }
                let urls = selectedFileURLs(changes: changes, selection: newSelection)
                if !urls.isEmpty {
                    QuickLookController.shared.updateIfVisible(urls: urls)
                }
            }
            .onShortcut(.stageOrUnstage) {
                let targets = changes.filter { selection.wrappedValue.contains($0.id) }
                guard !targets.isEmpty, isStaged ? !model.isUnstaging : !model.isStaging else { return false }
                Task {
                    if isStaged { await model.unstage(targets) } else { await model.stage(targets) }
                }
                return true
            }
            .onShortcut(.discardSelected) { discardSelected(in: changes, isStaged: isStaged) }
            .onShortcut(.discard) { discardSelected(in: changes, isStaged: isStaged) }
            .fileShortcuts(model) {
                changes.filter { selection.wrappedValue.contains($0.id) }.map(\.path)
            }
        }
        .overlay {
            if isStaged ? isTargetingStaged : isTargetingUnstaged {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items: items, intoStaged: isStaged)
        } isTargeted: { targeted in
            if isStaged {
                isTargetingStaged = targeted
            } else {
                isTargetingUnstaged = targeted
            }
        }
    }

    private func discardSelected(in changes: [LocalChange], isStaged: Bool) -> Bool {
        let targets = changes.filter { model.selectedUnstaged.contains($0.id) }
        guard !isStaged, !targets.isEmpty else { return false }
        model.activeSheet = .discard(targets)
        return true
    }

    private func emptyText(isStaged: Bool, isFiltered: Bool) -> String {
        if isFiltered { return "No matching files" }
        return isStaged ? "Stage files to include them in the next commit." : "All changes are staged."
    }

    private func selectedFileURLs(changes: [LocalChange], selection: Set<String>) -> [URL] {
        changes
            .filter { selection.contains($0.id) && model.fileExistsOnDisk($0.path) }
            .compactMap { model.fileURL(for: $0.path) }
    }

    private func handleDrop(items: [String], intoStaged: Bool) -> Bool {
        let payloads = items.compactMap(StagingDragPayload.decode).filter { $0.fromStaged != intoStaged }
        let ids = Set(payloads.flatMap(\.ids))
        guard !ids.isEmpty else { return false }
        if intoStaged {
            let targets = model.unstaged.filter { ids.contains($0.id) }
            guard !targets.isEmpty else { return false }
            Task { await model.stage(targets) }
        } else {
            let targets = model.staged.filter { ids.contains($0.id) }
            guard !targets.isEmpty else { return false }
            Task { await model.unstage(targets) }
        }
        return true
    }

    private func toggleFolder(_ path: String, isStaged: Bool) {
        if isStaged {
            if collapsedStagedFolders.contains(path) {
                collapsedStagedFolders.remove(path)
            } else {
                collapsedStagedFolders.insert(path)
            }
        } else {
            if collapsedUnstagedFolders.contains(path) {
                collapsedUnstagedFolders.remove(path)
            } else {
                collapsedUnstagedFolders.insert(path)
            }
        }
    }

    private func changeRowContent(_ change: LocalChange, isStaged: Bool, isInTree: Bool) -> some View {
        // A struct in a one-view container, so List counts its rows without building them,
        // and builds the gestures and menus only for rows on screen.
        ZStack(alignment: .leading) {
            LocalChangeRow(model: model, change: change, isStaged: isStaged, isInTree: isInTree)
        }
    }
}

/// Not observed: a cache filled while drawing.
private final class TreeCache {
    private var built: [Bool: (changes: [LocalChange], tree: [FileChangeTreeNode<LocalChange>])] = [:]

    func tree(for changes: [LocalChange], isStaged: Bool) -> [FileChangeTreeNode<LocalChange>] {
        if let cached = built[isStaged], cached.changes == changes { return cached.tree }
        let tree = FileChangeTree.build(from: changes, id: \.id, path: \.path)
        built[isStaged] = (changes, tree)
        return tree
    }
}

/// A Local Changes row: drag, double-click to stage or unstage, and its context menu.
private struct LocalChangeRow: View {
    let model: RepoModel
    let change: LocalChange
    let isStaged: Bool
    let isInTree: Bool

    var body: some View {
        ChangeRowView(change: change, isStaged: isStaged, isInTree: isInTree)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .draggable(dragPayload(for: change, isStaged: isStaged))
            .selectsOnPress {
                // A row of several selected ones may be the start of a drag of them all: the list decides on release.
                if isStaged {
                    if !model.selectedStaged.contains(change.id) { model.selectedStaged = [change.id] }
                } else if !model.selectedUnstaged.contains(change.id) {
                    model.selectedUnstaged = [change.id]
                }
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                Task {
                    if isStaged {
                        await model.unstage([change])
                    } else {
                        await model.stage([change])
                    }
                }
            })
            .accessibilityAction(named: isStaged ? "Unstage" : "Stage") {
                Task {
                    if isStaged {
                        await model.unstage([change])
                    } else {
                        await model.stage([change])
                    }
                }
            }
            // Built when the menu opens, not with every row: it reads the disk.
            .contextMenu { LocalChangeMenu(model: model, change: change, isStaged: isStaged) }
    }

    private func dragPayload(for change: LocalChange, isStaged: Bool) -> String {
        let selected = isStaged ? model.selectedStaged : model.selectedUnstaged
        let source = isStaged ? model.staged : model.unstaged
        let ids: [String] = selected.contains(change.id)
            ? source.filter { selected.contains($0.id) }.map(\.id)
            : [change.id]
        return StagingDragPayload(fromStaged: isStaged, ids: ids).encode()
    }
}

/// The context menu of a Local Changes row.
private struct LocalChangeMenu: View {
    let model: RepoModel
    let change: LocalChange
    let isStaged: Bool

    var body: some View {
        if model.fileExistsOnDisk(change.path) {
            Button("Quick Look") {
                if let url = model.fileURL(for: change.path) {
                    QuickLookController.shared.preview(urls: [url])
                }
            }
            Button("Open File") { model.openFile(change.path) }
                .keyboardShortcut(.openFile)
            Button("Show in Finder") { model.revealFile(change.path) }
            Divider()
        }
        if change.index != .added && change.workTree != .untracked && change.workTree != .added {
            Button("Blame") { model.activeSheet = .blame(path: change.path, revision: change.committedRevision) }
            Button("File History") { model.activeSheet = .fileHistory(path: change.path, isDirectory: false) }
            let folder = (change.path as NSString).deletingLastPathComponent
            if !folder.isEmpty {
                Button("Folder History") { model.activeSheet = .fileHistory(path: folder, isDirectory: true) }
            }
            Divider()
        }
        if isStaged {
            Button("Unstage") {
                let targets = model.selectedStaged.contains(change.id)
                    ? model.staged.filter { model.selectedStaged.contains($0.id) }
                    : [change]
                Task { await model.unstage(targets) }
            }
            Button("Save as Patch…") {
                let targets = model.selectedStaged.contains(change.id)
                    ? model.staged.filter { model.selectedStaged.contains($0.id) }
                    : [change]
                model.saveLocalChangesAsPatch(targets, isStaged: true)
            }
        } else if change.isConflicted {
            let targets = model.selectedUnstaged.contains(change.id)
                ? model.unstaged.filter { model.selectedUnstaged.contains($0.id) && $0.isConflicted }
                : [change]
            if change.conflictReason.canUseMergeTool {
                Button("Resolve Conflicts…") { model.activeSheet = .resolveConflicts(change) }
            }
            Button("Use \(model.conflictSideNames.mine)") {
                Task { await model.resolveConflict(targets, side: .mine) }
            }
            Button("Use \(model.conflictSideNames.theirs)") {
                Task { await model.resolveConflict(targets, side: .theirs) }
            }
            if change.conflictReason.canUseMergeTool {
                Button("Open Merge Tool") {
                    Task {
                        do {
                            try await model.openExternalMergeTool(for: change)
                        } catch {
                            model.localChangesError = error.localizedDescription
                        }
                    }
                }
            }
            Divider()
            Button("Stage") {
                Task { await model.stage(targets) }
            }
        } else {
            Button("Stage") {
                let targets = model.selectedUnstaged.contains(change.id)
                    ? model.unstaged.filter { model.selectedUnstaged.contains($0.id) }
                    : [change]
                Task { await model.stage(targets) }
            }
            Button("Stash Selected…") {
                let targets = model.selectedUnstaged.contains(change.id)
                    ? model.unstaged.filter { model.selectedUnstaged.contains($0.id) }
                    : [change]
                model.activeSheet = .stash(targets)
            }
            Button("Save as Patch…") {
                let targets = model.selectedUnstaged.contains(change.id)
                    ? model.unstaged.filter { model.selectedUnstaged.contains($0.id) }
                    : [change]
                model.saveLocalChangesAsPatch(targets, isStaged: false)
            }
            if change.workTree != .untracked && change.index != .added {
                Button("Assume Unchanged") {
                    Task { await model.assumeUnchanged(change.path) }
                }
            }
            if change.workTree == .untracked {
                Menu("Add to .gitignore") {
                    Button("Ignore \"\(change.path)\"…") {
                        model.activeSheet = .addToIgnore(pattern: change.path)
                    }
                    let ext = (change.path as NSString).pathExtension
                    let dir = (change.path as NSString).deletingLastPathComponent
                    if !ext.isEmpty {
                        Button("Ignore all *.\(ext)…") {
                            model.activeSheet = .addToIgnore(pattern: "*.\(ext)")
                        }
                        if !dir.isEmpty {
                            Button("Ignore *.\(ext) in \(dir)…") {
                                model.activeSheet = .addToIgnore(pattern: "\(dir)/*.\(ext)")
                            }
                        }
                    }
                    if !dir.isEmpty {
                        Button("Ignore folder \(dir)/…") {
                            model.activeSheet = .addToIgnore(pattern: "\(dir)/")
                        }
                    }
                }
            }
            Divider()
            Button("Discard Changes…", role: .destructive) {
                let targets = model.selectedUnstaged.contains(change.id)
                    ? model.unstaged.filter { model.selectedUnstaged.contains($0.id) }
                    : [change]
                model.activeSheet = .discard(targets)
            }
            .keyboardShortcut(.discardSelected)
        }
        Divider()
        if model.isLFSEnabled {
            Menu("Git LFS") {
                Button("Track \"\(change.path)\"…") {
                    model.activeSheet = .lfsTrack(pattern: change.path)
                }
                let ext = (change.path as NSString).pathExtension
                if !ext.isEmpty {
                    Button("Track *.\(ext)…") {
                        model.activeSheet = .lfsTrack(pattern: "*.\(ext)")
                    }
                }
                if !model.remotes.isEmpty {
                    Divider()
                    Button("Lock") {
                        Task {
                            await model.runLFSAction { url, remote in
                                try await LFSCommand.lock(remote: remote, path: change.path, in: url)
                            }
                        }
                    }
                    Button("Unlock") {
                        Task {
                            await model.runLFSAction { url, remote in
                                try await LFSCommand.unlock(remote: remote, path: change.path, force: false, in: url)
                            }
                        }
                    }
                }
            }
            Divider()
        }
        Button("Copy Relative Path") { model.copyToPasteboard(change.path) }
            .keyboardShortcut(.copySelected)
        if let full = model.fileURL(for: change.path) {
            Button("Copy Full Path") { model.copyToPasteboard(full.path) }
                .keyboardShortcut(.copyFullPath)
        }
    }
}

struct ChangeRowView: View {
    let change: LocalChange
    let isStaged: Bool
    var isInTree = false

    private var state: ChangeState {
        isStaged ? change.index : change.workTree
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            FileStatusBadge(letter: state.badge, color: badgeColor)
                .help(state.label)
            FileTitleLabel(
                title: FileTitle(path: change.path, originalPath: change.originalPath),
                showsFolder: !isInTree
            )
            if !isStaged && change.isConflicted {
                Spacer(minLength: 0)
                Text("Conflict")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(SemanticColor.warning)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(state.label), \(change.path)")
    }

    private var badgeColor: Color {
        switch state {
        case .added: SemanticColor.added
        case .deleted: SemanticColor.deleted
        case .renamed, .copied: SemanticColor.renamed
        case .untracked: SemanticColor.untracked
        case .conflicted: SemanticColor.warning
        case .modified, .typeChanged: SemanticColor.modified
        case .none: .secondary
        }
    }
}
