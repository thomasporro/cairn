import GitCore
import SwiftUI

struct LocalChangesView: View {
    @Bindable var model: RepoModel

    private enum FocusList {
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
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }

                    Button("Abort", role: .destructive) {
                        Task { await model.abortInProgress() }
                    }
                    .buttonStyle(.glass)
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
            commitBox
        }
        .onChange(of: model.focusCommitMessageToken) { _, _ in
            focusedList = .commitMessage
        }
        .onChange(of: model.focusLocalChangesFilterToken) { _, _ in
            focusedList = .filter
        }
        .confirmationDialog("No Staged Changes", isPresented: $model.showConfirmEmptyCommit) {
            Button("Stage All and Commit") {
                Task { await model.performCommit(stageAllFirst: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("There are no staged changes to commit.")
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

    private var signingTooltip: String {
        let format = model.signingConfig.format.displayName
        if model.signingConfig.signingKey.isEmpty {
            return "Commits are signed automatically with \(format) (commit.gpgsign = true)"
        }
        return "Commits are signed automatically with \(format) key \(model.signingConfig.signingKey)"
    }

    private var commitBox: some View {
        let subjectLen = CommitCommand.subjectLength(of: model.commitMessage)
        let overGuide = subjectLen > CommitCommand.subjectGuideLength

        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text("Commit message")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.activeSheet = .conventionalCommit
                } label: {
                    Image(systemName: "text.badge.checkmark")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Build conventional commit message")
                .accessibilityLabel("Conventional Commit Builder")
                if !model.uiState.commitTemplates.isEmpty {
                    Menu("Templates") {
                        ForEach(model.uiState.commitTemplates) { template in
                            Button(template.name) {
                                model.commitMessage = template.apply(
                                    branch: model.currentBranch?.name ?? "",
                                    files: model.staged.map(\.path)
                                )
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.caption)
                    .help("Fill the message from a commit template (Repository Settings)")
                }
                Text("\(subjectLen)/\(CommitCommand.subjectGuideLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(overGuide ? SemanticColor.warning : .secondary)
                    .help("Recommended subject line length is \(CommitCommand.subjectGuideLength) characters")
            }
            .gridProbe("commitHeader", area: "commitBox")

            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.commitMessage)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: Layout.commitEditorMinHeight, maxHeight: Layout.commitEditorMaxHeight)
                    .scrollContentBackground(.hidden)
                    .padding(Space.xs)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .strokeBorder(overGuide ? SemanticColor.warning : Surface.hairline, lineWidth: 1)
                    )
                    .focused($focusedList, equals: .commitMessage)
                    .accessibilityLabel("Commit message")
                    .onChange(of: model.commitMessage) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            model.commitValidationError = nil
                        }
                    }
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.command) {
                            Task { await model.requestCommit() }
                            return .handled
                        }
                        return .ignored
                    }

                if model.commitMessage.isEmpty {
                    Text("Commit message")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .allowsHitTesting(false)
                }
            }
            .gridProbe("commitEditor", area: "commitBox")

            if let validationError = model.commitValidationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(SemanticColor.error)
                    .gridProbe("commitError", area: "commitBox")
            }

            HStack(spacing: Space.sm) {
                Toggle("Amend", isOn: Binding(
                    get: { model.useAmend },
                    set: { enabled in Task { await model.setAmend(enabled) } }
                ))
                .toggleStyle(.checkbox)

                if model.signingConfig.isEnabled {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                        Text(model.signingConfig.format.displayName)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(SemanticColor.added)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 2)
                    .background(SemanticColor.badgeFill(for: SemanticColor.added), in: Capsule())
                    .help(signingTooltip)
                    .accessibilityLabel("Commit signing enabled using \(model.signingConfig.format.displayName)")
                }

                Spacer()

                if model.isCommitting {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Commit") {
                    Task { await model.requestCommit() }
                }
                .buttonStyle(.glassProminent)
                .disabled(model.isCommitting)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Commit staged changes (⌘↩)")
            }
            .gridProbe("commitActions", area: "commitBox")
        }
        .padding(Space.md)
        .background(.bar)
        .gridArea("commitBox", inset: Space.md)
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
                    Button("Blame") { model.activeSheet = .blame(path: change.path, revision: "HEAD") }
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
                    Button("Use Mine") {
                        Task { await model.resolveConflict(targets, side: .mine) }
                    }
                    Button("Use Theirs") {
                        Task { await model.resolveConflict(targets, side: .theirs) }
                    }
                    Button("Open Merge Tool") {
                        Task {
                            do {
                                try await model.openExternalMergeTool(for: change)
                            } catch {
                                model.localChangesError = error.localizedDescription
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
