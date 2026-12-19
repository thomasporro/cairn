import GitCore
import SwiftUI

/// Recover Lost Work: the copies Cairn saved before actions that remove work, by day, with their
/// files compared with the disk now. Not in C#.
struct RecoverySheet: View {
    @Bindable var model: RepoModel
    let initialSelection: String?
    let onDismiss: () -> Void

    @Bindable private var settings = AppSettings.shared
    @State private var snapshots: [RecoverySnapshot]?
    @State private var selection: RecoverySnapshot.ID?
    @State private var files: [FileChange] = []
    @State private var selectedFile: FileChange.ID?
    @State private var diff: RecoveryDiffSource?
    @State private var allWorktrees = false
    @State private var used: Int64 = 0
    @State private var confirmDelete = false
    @State private var isWorking = false

    private var current: String { model.url?.resolvingSymlinksInPath().path ?? "" }

    private var visible: [RecoverySnapshot] {
        guard !allWorktrees else { return snapshots ?? [] }
        return (snapshots ?? []).filter { Self.same($0.worktree, current) || !FileManager.default.fileExists(atPath: $0.worktree) }
    }

    private var hasOtherWorktrees: Bool {
        (snapshots ?? []).contains { !Self.same($0.worktree, current) }
    }

    private var selected: RecoverySnapshot? { visible.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let snapshots, snapshots.isEmpty || visible.isEmpty {
                emptyState
            } else if snapshots == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    timeline
                        .frame(minWidth: Layout.fileHistoryListMin, idealWidth: Layout.fileHistoryListIdeal, maxWidth: Layout.fileHistoryListMax)
                    detail
                        .frame(minWidth: Layout.fileHistoryListMin, idealWidth: Layout.fileHistoryListIdeal, maxWidth: Layout.fileHistoryListMax)
                    DiffView(target: diff.map { .recovery($0) }, repoURL: model.url, sideBySide: $model.diffSideBySide)
                        .frame(minWidth: Layout.detailMin, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer
        }
        .frame(width: Layout.recoverySheetWidth, height: Layout.blameSheetHeight)
        .gridArea("recoverySheet", inset: 0)
        .task { await load() }
        .task(id: selection) { await loadFiles() }
        .task(id: "\(selection ?? "")|\(selectedFile ?? "")") {
            guard let selected, let path = selectedFile, let url = model.url else { return diff = nil }
            diff = await RecoveryStore.shared.diffSource(path, in: selected, forRepoAt: url)
        }
        .confirmationDialog("Delete the Saved Copies of This Repository?", isPresented: $confirmDelete) {
            Button("Delete Copies", role: .destructive) {
                Task {
                    if let url = model.url { try? await RecoveryStore.shared.deleteAll(forRepoAt: url) }
                    await load()
                }
            }
        } message: {
            Text("What they hold can no longer be recovered.")
        }
    }

    // MARK: - Header and footer

    private var header: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: Zoom.pt(16), weight: .semibold))
                .foregroundStyle(SheetTone.neutral.tint)
                .frame(width: Layout.sheetIconBadgeSize, height: Layout.sheetIconBadgeSize)
                .glassEffect(.regular.tint(SheetTone.neutral.glassTint), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recover Lost Work").font(.scaled(.headline))
                Text("Copies Cairn saved before actions that remove work, kept \(settings.value.recoveryDays) \(settings.value.recoveryDays == 1 ? "day" : "days").")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if hasOtherWorktrees {
                Picker("Show", selection: $allWorktrees) {
                    Text("This Worktree").tag(false)
                    Text("All Worktrees").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Show the copies of this worktree or of every worktree of the repository")
            }
            Button("Done", action: onDismiss)
                .zoomedButtonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.cancelAction)
        }
        .padding(Space.margin)
        .gridProbe("recoveryHeader", area: "recoverySheet")
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(RecoveryCopy.coverage)
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.md)
            VStack(alignment: .trailing, spacing: Space.xs) {
                if used > 0 {
                    Text("\(RecoveryCopy.size(used)) used")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("Delete Copies…", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.secondaryGlass)
                    .disabled((snapshots ?? []).isEmpty)
                    .help("Delete every saved copy of this repository")
            }
        }
        .padding(Space.margin)
    }

    @ViewBuilder
    private var emptyState: some View {
        if !settings.value.recoveryEnabled {
            ContentUnavailableView {
                Label("Recover Lost Work Is Off", systemImage: "clock.badge.xmark")
            } description: {
                Text("Cairn saves no copy before you discard changes, reset, or delete a branch or stash.")
            } actions: {
                Button("Turn On") { settings.value.recoveryEnabled = true }
                    .zoomedButtonStyle(.glassProminent)
            }
            .zoomedEmptyState()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "No Saved Copies",
                systemImage: "clock.arrow.circlepath",
                description: Text("When you discard changes, reset, delete a branch or stash, force push or remove a worktree, Cairn saves a copy here first.")
            )
            .zoomedEmptyState()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Timeline

    private var timeline: some View {
        List(selection: $selection) {
            ForEach(Self.days(visible), id: \.day) { group in
                Section(Self.dayTitle(group.day)) {
                    ForEach(group.items) { snapshot in
                        timelineRow(snapshot).tag(snapshot.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .zoomedListRows()
        .accessibilityLabel("Saved copies")
    }

    private func timelineRow(_ snapshot: RecoverySnapshot) -> some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: Self.symbol(for: snapshot))
                .foregroundStyle(.secondary)
                .frame(width: Layout.statusBadgeSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.title).lineLimit(1).truncationMode(.middle)
                Text(Self.subtitle(snapshot, current: current))
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if !snapshot.skipped.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                    .help("Some files were too big to save")
                    .accessibilityLabel("Some files not saved")
            }
        }
        .help("\(snapshot.title)\n\(snapshot.date.formatted(date: .abbreviated, time: .shortened))\n\(snapshot.worktree)")
        .accessibilityElement(children: .combine)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let selected {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(selected.title).font(.scaled(.headline)).lineLimit(2)
                    Text("\(selected.date.formatted(date: .abbreviated, time: .standard))\(selected.branch.map { " · \($0)" } ?? "")")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                    if !FileManager.default.fileExists(atPath: selected.worktree) {
                        SheetBanner(kind: .warning, message: "The worktree \((selected.worktree as NSString).lastPathComponent) no longer exists. Restore puts files into this one.")
                    }
                    if !selected.skipped.isEmpty {
                        SheetBanner(kind: .warning, message: "Not saved, over \(RecoveryCopy.maxFileSize): "
                            + selected.skipped.map { "\($0.path) (\(RecoveryCopy.size($0.size)))" }.joined(separator: ", "))
                    }
                    ForEach(selected.refs, id: \.rev) { ref in refRow(ref) }
                }
                .padding(Space.md)

                if selected.hasFiles {
                    Divider()
                    List(files, selection: $selectedFile) { file in
                        HStack(spacing: Space.sm) {
                            Text(file.status)
                                .font(.scaled(.caption).monospaced().bold())
                                .frame(width: Layout.statusBadgeSize, height: Layout.statusBadgeSize)
                                .background(SemanticColor.badgeFill(for: SemanticColor.forStatus(file.status)),
                                            in: RoundedRectangle(cornerRadius: Radius.badge))
                                .foregroundStyle(SemanticColor.forStatus(file.status))
                            Text(file.path).lineLimit(1).truncationMode(.middle).help(file.path)
                        }
                        .tag(file.id)
                        .contextMenu { fileMenu(file.path, in: selected) }
                    }
                    .listStyle(.inset)
                    .zoomedListRows()
                    .overlay {
                        if files.isEmpty {
                            ContentUnavailableView("Nothing to Restore", systemImage: "checkmark.circle",
                                                   description: Text("These files were deleted at the time, or are the same as the commit."))
                                .zoomedEmptyState()
                        }
                    }
                    Divider()
                    HStack(spacing: Space.sm) {
                        Button("Restore File") {
                            if let path = selectedFile { run { await model.restoreRecovery([path], from: selected) } }
                        }
                        .buttonStyle(.secondaryGlass)
                        .disabled(selectedFile == nil || isWorking)
                        .help("Write the saved version of the selected file over the one on disk")
                        Spacer()
                        Button(files.count == 1 ? "Restore 1 File" : "Restore All \(files.count) Files") {
                            run { await model.restoreRecovery(files.map(\.path), from: selected) }
                        }
                        .zoomedButtonStyle(.glassProminent)
                        .disabled(files.isEmpty || isWorking)
                        .help("Write every saved file over the one on disk. A copy of what they replace is saved first.")
                    }
                    .padding(Space.md)
                } else {
                    Spacer()
                }
            }
        } else {
            ContentUnavailableView("Select a Copy", systemImage: "clock.arrow.circlepath")
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func fileMenu(_ path: String, in snapshot: RecoverySnapshot) -> some View {
        Button("Restore") { run { await model.restoreRecovery([path], from: snapshot) } }
        Button("Restore Staged Version") { run { await model.restoreRecovery([path], from: snapshot, staged: true) } }
        Divider()
        Button("Save As…") { run { await model.saveRecoveredFile(path, from: snapshot) } }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }

    private func refRow(_ ref: RecoverySnapshot.SavedRef) -> some View {
        let isStash = ref.restoreAs.isEmpty
        let name = isStash ? (ref.subject ?? ref.rev) : ref.rev.replacingOccurrences(of: "refs/heads/", with: "")
            .replacingOccurrences(of: "refs/remotes/", with: "")
        let recreates = !isStash && name.hasSuffix(ref.restoreAs) && ref.rev.hasPrefix("refs/heads/")
        let label = isStash ? "Restore Stash" : recreates ? "Recreate Branch" : "Create Branch"
        return HStack(spacing: Space.sm) {
            Image(systemName: isStash ? "archivebox" : "arrow.triangle.branch")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(recreates || isStash ? String(ref.sha.prefix(10)) : "\(ref.sha.prefix(10)) → \(ref.restoreAs)")
                    .font(.scaled(.caption).monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.sm)
            Button(label) { run { await model.restoreRecoveredRef(ref) } }
                .buttonStyle(.secondaryGlass)
                .disabled(isWorking)
                .help(isStash ? "Put this stash back on the stash list" : "Create the branch \(ref.restoreAs) at \(ref.sha.prefix(10))")
        }
    }

    // MARK: - Loading

    private func run(_ work: @escaping @MainActor () async -> Void) {
        Task {
            isWorking = true
            await work()
            isWorking = false
            await load()
        }
    }

    private func load() async {
        guard let url = model.url else { return }
        let loaded = await RecoveryStore.shared.snapshots(forRepoAt: url)
        used = await RecoveryStore.shared.diskUsage(forRepoAt: url)
        snapshots = loaded
        if let initialSelection, selection == nil, loaded.contains(where: { $0.id == initialSelection }) {
            allWorktrees = !loaded.contains { $0.id == initialSelection && Self.same($0.worktree, current) }
            selection = initialSelection
        } else if selection == nil || !visible.contains(where: { $0.id == selection }) {
            selection = visible.first?.id
        }
    }

    private func loadFiles() async {
        guard let selected, let url = model.url else { files = []; return }
        let loaded = await RecoveryStore.shared.files(of: selected, forRepoAt: url)
        guard !Task.isCancelled else { return }
        files = loaded
        if selectedFile == nil || !loaded.contains(where: { $0.id == selectedFile }) { selectedFile = loaded.first?.id }
    }

    // MARK: - Words

    static func same(_ a: String, _ b: String) -> Bool {
        URL(fileURLWithPath: a).resolvingSymlinksInPath().path == URL(fileURLWithPath: b).resolvingSymlinksInPath().path
    }

    static func days(_ snapshots: [RecoverySnapshot]) -> [(day: Date, items: [RecoverySnapshot])] {
        let calendar = Calendar.current
        var groups: [(day: Date, items: [RecoverySnapshot])] = []
        for snapshot in snapshots {
            let day = calendar.startOfDay(for: snapshot.date)
            if groups.last?.day == day { groups[groups.count - 1].items.append(snapshot) } else { groups.append((day, [snapshot])) }
        }
        return groups
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func subtitle(_ snapshot: RecoverySnapshot, current: String) -> String {
        var parts = [snapshot.date.formatted(date: .omitted, time: .shortened)]
        if !same(snapshot.worktree, current) { parts.append((snapshot.worktree as NSString).lastPathComponent) }
        if let branch = snapshot.branch { parts.append(branch) }
        if let paths = snapshot.paths { parts.append(paths.count == 1 ? (paths[0] as NSString).lastPathComponent : "\(paths.count) files") }
        if !snapshot.refs.isEmpty, snapshot.paths == nil, !snapshot.hasFiles {
            parts.append(snapshot.refs.count == 1 ? String(snapshot.refs[0].sha.prefix(7)) : "\(snapshot.refs.count) refs")
        }
        return parts.joined(separator: " · ")
    }

    static func symbol(for snapshot: RecoverySnapshot) -> String {
        let title = snapshot.title
        if title.hasPrefix("Remove Worktree") { return "folder.badge.minus" }
        if title.contains("Stash") { return "archivebox" }
        if title.contains("Push") || title.hasPrefix("Delete Remote") { return "arrow.up.circle" }
        if title.contains("Branch") { return "arrow.triangle.branch" }
        if title.hasPrefix("Reset") || title.hasPrefix("Abort") { return "arrow.counterclockwise" }
        return "doc.on.doc"
    }
}
