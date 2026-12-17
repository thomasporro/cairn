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

    var body: some View {
        VStack(spacing: 0) {
            if let inProgress = model.inProgressState {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("\(inProgress.operation.title) in progress")
                            .font(.caption.weight(.semibold))
                        if model.hasConflicts {
                            Text("Resolve conflicts before continuing.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Continue") {
                        Task { await model.continueInProgress() }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    .disabled(model.hasConflicts)
                    .help(model.hasConflicts ? "Resolve all conflicts before continuing" : "Continue \(inProgress.operation.title.lowercased())")

                    if inProgress.operation.canSkip {
                        Button("Skip") {
                            Task { await model.skipInProgress() }
                        }
                        .buttonStyle(.secondaryGlass)
                        .controlSize(.small)
                    }

                    Button("Abort", role: .destructive) {
                        Task { await model.abortInProgress() }
                    }
                    .buttonStyle(.secondaryGlass)
                    .controlSize(.small)
                }
                .padding(Space.sm)
                .background(Surface.warningFill)
                .overlay(alignment: .bottom) { Divider() }
            } else if model.hasConflicts {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.warning)
                    Text("Conflicts detected. Resolve conflicted files before continuing.")
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                .padding(Space.sm)
                .background(Surface.warningFill)
                .overlay(alignment: .bottom) { Divider() }
            }

            if let error = model.localChangesError {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(error)
                        .font(.caption)
                        .lineLimit(3)
                    Spacer()
                    Button("Dismiss") { model.localChangesError = nil }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
                .padding(Space.sm)
                .background(Surface.errorFill)
                Divider()
            }

            if model.unstaged.isEmpty && model.staged.isEmpty {
                VStack {
                    Text("No Local Changes")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                localChangesFilterBar
                Divider()
                VSplitView {
                    sectionList(
                        title: isFiltering
                            ? "Unstaged (\(filteredUnstaged.count)/\(model.unstaged.count))"
                            : "Unstaged (\(model.unstaged.count))",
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
                        title: isFiltering
                            ? "Staged (\(filteredStaged.count)/\(model.staged.count))"
                            : "Staged (\(model.staged.count))",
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

    private var localChangesFilterBar: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter files…", text: $model.localChangesFilter)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($focusedList, equals: .filter)
                .accessibilityLabel("Filter local changes")
                .onExitCommand {
                    if !model.localChangesFilter.isEmpty {
                        model.localChangesFilter = ""
                    } else {
                        focusedList = nil
                    }
                }
            if !model.localChangesFilter.isEmpty {
                Button {
                    model.localChangesFilter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear file filter")
                .accessibilityLabel("Clear file filter")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .background(.bar)
    }

    @ViewBuilder
    private func sectionList(
        title: String,
        changes: [LocalChange],
        isStaged: Bool,
        selection: Binding<Set<String>>,
        focusTarget: FocusList,
        otherFocusTarget: FocusList
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.secondary)

                if (isStaged && model.isUnstaging) || (!isStaged && model.isStaging) {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                if !isStaged {
                    FileChangeViewModeToggle(mode: $changesViewMode)
                }

                if isStaged {
                    Button {
                        Task { await model.unstageSelected() }
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.selectedStaged.isEmpty || model.isUnstaging)
                    .help("Unstage selected files")
                    .accessibilityLabel("Unstage")

                    Button {
                        Task { await model.unstageAll() }
                    } label: {
                        Image(systemName: "arrow.up.to.line")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.staged.isEmpty || model.isUnstaging)
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .help("Unstage all changes (⌘⇧U)")
                    .accessibilityLabel("Unstage All")
                } else {
                    Button {
                        Task { await model.stageSelected() }
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.selectedUnstaged.isEmpty || model.isStaging)
                    .help("Stage selected files")
                    .accessibilityLabel("Stage")

                    Button {
                        Task { await model.stageAll() }
                    } label: {
                        Image(systemName: "arrow.down.to.line")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.unstaged.isEmpty || model.isStaging)
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .help("Stage all changes (⌘⌥S)")
                    .accessibilityLabel("Stage All")
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(.bar)

            Divider()

            List(selection: selection) {
                if changesViewMode == .tree {
                    let collapsed = isStaged ? collapsedStagedFolders : collapsedUnstagedFolders
                    let tree = FileChangeTree.build(from: changes, id: \.id, path: \.path)
                    let rows = FileChangeTree.flatten(tree, collapsedFolders: collapsed)
                    ForEach(rows) { row in
                        switch row.node.kind {
                        case .folder(let fileCount):
                            let isExpanded = !collapsed.contains(row.node.path)
                            HStack(spacing: Space.xs) {
                                Button {
                                    toggleFolder(row.node.path, isStaged: isStaged)
                                } label: {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .frame(width: Space.md, height: Space.md)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(isExpanded ? "Collapse \(row.node.name)" : "Expand \(row.node.name)")

                                Image(systemName: isExpanded ? "folder.fill" : "folder")
                                    .foregroundStyle(.secondary)
                                    .frame(width: Space.lg)

                                Text(row.node.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(row.node.path)

                                Spacer()

                                Text("\(fileCount)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, CGFloat(row.depth) * Space.lg)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                toggleFolder(row.node.path, isStaged: isStaged)
                            }

                        case .file(let change):
                            changeRowContent(change, isStaged: isStaged, displayName: row.node.name)
                                .padding(.leading, CGFloat(row.depth) * Space.lg)
                                .tag(change.id)
                        }
                    }
                } else {
                    ForEach(changes) { change in
                        changeRowContent(change, isStaged: isStaged, displayName: nil)
                            .tag(change.id)
                    }
                }
            }
            .listStyle(.inset)
            .focused($focusedList, equals: focusTarget)
            .onKeyPress(.tab) {
                focusedList = otherFocusTarget
                return .handled
            }
            .onKeyPress(.space) {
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
            .onKeyPress(keys: [.delete]) { press in
                guard !isStaged, press.modifiers.contains(.command), !model.selectedUnstaged.isEmpty else {
                    return .ignored
                }
                let targets = model.unstaged.filter { model.selectedUnstaged.contains($0.id) }
                if !targets.isEmpty {
                    model.activeSheet = .discard(targets)
                    return .handled
                }
                return .ignored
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

    private func selectedFileURLs(changes: [LocalChange], selection: Set<String>) -> [URL] {
        changes
            .filter { selection.contains($0.id) && model.fileExistsOnDisk($0.path) }
            .compactMap { model.fileURL(for: $0.path) }
    }

    private func dragPayload(for change: LocalChange, isStaged: Bool) -> String {
        let selected = isStaged ? model.selectedStaged : model.selectedUnstaged
        let source = isStaged ? model.staged : model.unstaged
        let ids: [String] = selected.contains(change.id)
            ? source.filter { selected.contains($0.id) }.map(\.id)
            : [change.id]
        return StagingDragPayload(fromStaged: isStaged, ids: ids).encode()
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

    @ViewBuilder
    private func changeRowContent(_ change: LocalChange, isStaged: Bool, displayName: String?) -> some View {
        ChangeRowView(change: change, isStaged: isStaged, displayName: displayName)
            .contentShape(Rectangle())
            .draggable(dragPayload(for: change, isStaged: isStaged))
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
            .contextMenu {
                if model.fileExistsOnDisk(change.path) {
                    Button("Quick Look") {
                        if let url = model.fileURL(for: change.path) {
                            QuickLookController.shared.preview(urls: [url])
                        }
                    }
                    Button("Open File") { model.openFile(change.path) }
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
                    Button("Use Mine") {
                        Task { await model.resolveConflict(targets, side: .mine) }
                    }
                    Button("Use Theirs") {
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
                if let full = model.fileURL(for: change.path) {
                    Button("Copy Full Path") { model.copyToPasteboard(full.path) }
                }
            }
    }
}

struct ChangeRowView: View {
    let change: LocalChange
    let isStaged: Bool
    var displayName: String? = nil

    private var state: ChangeState {
        isStaged ? change.index : change.workTree
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            if !isStaged && change.isConflicted {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                    .help("Conflict")
                statusBadge
                Text("Conflict")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SemanticColor.warning)
            } else {
                statusBadge
            }

            if !change.originalPath.isEmpty {
                Text(displayName ?? "\(change.originalPath) → \(change.path)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(change.originalPath) → \(change.path)")
            } else {
                Text(displayName ?? change.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(change.path)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(state.label), \(change.path)")
    }

    private var statusBadge: some View {
        Text(state.badge)
            .font(.caption.monospaced().bold())
            .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
            .background(SemanticColor.badgeFill(for: badgeColor),
                        in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
            .foregroundStyle(badgeColor)
            .help(state.label)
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
