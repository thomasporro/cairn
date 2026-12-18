import AppKit
import GitCore
import SwiftUI

/// Resolves the conflicts of one file, mirrors C# `Views/MergeConflictEditor.axaml`: Mine and Theirs side by
/// side, the result below, all three scrolling together.
struct ConflictEditorSheet: View {
    @Bindable var model: RepoModel
    let change: LocalChange
    /// Choices already made, for snapshots.
    let previewResolutions: [ConflictResolution?]
    let onDismiss: () -> Void

    @State private var document: ConflictDocument?
    @State private var resolutions: [ConflictResolution?] = []
    @State private var rows: [ConflictRow] = []
    /// What each change replaced, for Undo.
    @State private var history: [(conflict: Int, resolution: ConflictResolution?)] = []
    @State private var textWidth: CGFloat = 0
    /// The conflict the arrow buttons and the keyboard shortcuts work on.
    @State private var current = 0
    @State private var scroll = ConflictScroll()
    @State private var sides: (mine: ConflictSideLabel, theirs: ConflictSideLabel)?
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var changedOnDisk = false
    @State private var isSaving = false
    @State private var confirmClose = false

    /// Three panes need room, so the sheet grows with the window it opens on.
    @State private var sheetHeight: CGFloat = {
        let window = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
        let available = (window?.frame.height ?? 0) - Layout.conflictSheetWindowInset
        let height = min(max(available, Layout.conflictSheetMinHeight), Layout.conflictSheetMaxHeight)
        return (height / Space.xs).rounded(.down) * Space.xs
    }()

    private var unresolvedCount: Int { resolutions.count { $0 == nil } }
    private var hasChoices: Bool { unresolvedCount < resolutions.count }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Resolve Conflicts", subtitle: change.path, symbol: "arrow.triangle.merge") {
                if document != nil, !resolutions.isEmpty { progress }
            }
            .padding(Space.margin)
            .gridProbe("conflictEditorHeader", area: "conflictEditor")

            banner

            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()

            footer
        }
        .frame(width: Layout.conflictSheetWidth, height: sheetHeight)
        .gridArea("conflictEditor", inset: 0)
        .noInitialFocus()
        .task { await load() }
        .onChange(of: model.localChangesRevision) { Task { await checkDisk() } }
        .confirmationDialog("Discard Your Choices?", isPresented: $confirmClose) {
            Button("Discard Choices", role: .destructive, action: onDismiss)
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The file stays as it is, with its conflicts.")
        }
    }

    private var progress: some View {
        HStack(spacing: Space.md) {
            Label(
                unresolvedCount == 0
                    ? "All conflicts resolved"
                    : "\(unresolvedCount) of \(resolutions.count) \(resolutions.count == 1 ? "conflict" : "conflicts") left",
                systemImage: unresolvedCount == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
            )
            .foregroundStyle(unresolvedCount == 0 ? SemanticColor.added : SemanticColor.warning)
            .font(.scaled(.callout).monospacedDigit())

            HStack(spacing: 0) {
                Button("Previous Conflict", systemImage: "chevron.up") { step(-1) }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .help("Go to the previous unresolved conflict (⌘↑)")
                Button("Next Conflict", systemImage: "chevron.down") { step(1) }
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .help("Go to the next unresolved conflict (⌘↓)")
            }
            .buttonStyle(.quietIcon)
            .disabled(unresolvedCount == 0)
        }
        .background { shortcuts }
    }

    /// Here and not on the buttons beside each conflict: those are gone while their row is scrolled out of view.
    private var shortcuts: some View {
        Group {
            Button("Use \(model.conflictSideNames.mine)") { resolveCurrent(.mine) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Use \(model.conflictSideNames.theirs)") { resolveCurrent(.theirs) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Undo", action: undo)
                .keyboardShortcut("z", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var banner: some View {
        Group {
            if changedOnDisk {
                SheetBanner(kind: .warning, message: "The file changed on disk. Reload it to resolve the new version; your choices start over.") {
                    Button("Reload") { Task { await load() } }
                }
            } else if let saveError {
                SheetBanner(kind: .error, message: saveError)
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.bottom, Space.lg)
    }

    @ViewBuilder
    private var content: some View {
        if let loadError {
            ContentUnavailableView("Can’t Resolve This File Here", systemImage: "doc.badge.ellipsis", description: Text(loadError))
                .zoomedEmptyState()
        } else if document != nil, resolutions.isEmpty {
            ContentUnavailableView(
                "No Conflicts Left",
                systemImage: "checkmark.circle",
                description: Text("This file has no conflict markers. Save and Stage marks it as resolved.")
            )
            .zoomedEmptyState()
        } else if document != nil {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    pane(.mine, title: model.conflictSideNames.mine, label: sides?.mine)
                    Divider()
                    pane(.theirs, title: model.conflictSideNames.theirs, label: sides?.theirs)
                }
                Divider()
                pane(.result, title: "Result", label: nil)
            }
        } else {
            ProgressView()
        }
    }

    private func pane(_ pane: ConflictPane, title: String, label: ConflictSideLabel?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(title).fontWeight(.semibold)
                if let label {
                    Text(label.name).fontWeight(.medium).layoutPriority(1)
                    Text(label.subject).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.scaled(.callout))
            .lineLimit(1)
            .help(label?.subject ?? "")
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .background(.bar)
            Divider()
            ConflictPaneView(
                pane: pane,
                title: title,
                names: model.conflictSideNames,
                rows: rows,
                textWidth: textWidth,
                resolutions: resolutions,
                current: current,
                scroll: scroll,
                lineCount: { side, conflict in document?.lineCount(of: side, in: conflict) ?? 0 },
                pickedCount: { side, conflict in
                    resolutions[conflict].flatMap { document?.pickedCount(of: side, in: conflict, by: $0) } ?? 0
                },
                resolve: resolve,
                toggle: { conflict, side, offset in
                    guard let document else { return }
                    resolve(conflict, document.toggling(offset, of: side, in: conflict, from: resolutions[conflict]))
                }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        GlassEffectContainer(spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                if loadError != nil {
                    Button("Open Merge Tool", action: openMergeTool)
                        .buttonStyle(.secondaryGlass)
                }
                Spacer()
                if isSaving { ProgressView().controlSize(Zoom.controlSize(.small)) }
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.secondaryGlass)
                Button("Save and Stage", action: save)
                    .keyboardShortcut(.defaultAction)
                    .zoomedButtonStyle(.glassProminent)
                    .disabled(document == nil || unresolvedCount > 0 || changedOnDisk || isSaving)
                    .help(unresolvedCount > 0 ? "Resolve every conflict first" : "Write the result to the file and stage it (↩)")
            }
        }
        .buttonBorderShape(.capsule)
        .padding(Space.margin)
        .gridProbe("conflictEditorFooter", area: "conflictEditor")
    }

    private func load() async {
        guard let url = model.url else { return }
        do {
            let loaded = try await ConflictEditor.load(change.path, in: url)
            guard !Task.isCancelled else { return }
            document = loaded
            resolutions = previewResolutions.count == loaded.regions.count
                ? previewResolutions
                : Array(repeating: nil, count: loaded.regions.count)
            history = []
            loadError = nil
            rows = loaded.rows(resolutions)
            textWidth = measuredTextWidth()
            // Nothing is chosen yet, except in snapshots.
            current = resolutions.firstIndex { if case .lines = $0 { true } else { false } } ?? 0
            scroll.open(atRow: firstRow(of: current), in: rows)
        } catch {
            guard !Task.isCancelled else { return }
            document = nil
            resolutions = []
            rows = []
            loadError = error.localizedDescription
        }
        changedOnDisk = false
        saveError = nil
        sides = await model.conflictSideLabels()
    }

    /// Another app, or git itself, may write the file while the sheet is open.
    private func checkDisk() async {
        guard let url = model.url, !isSaving, !changedOnDisk else { return }
        guard let document else { return await load() }
        guard await !ConflictEditor.isCurrent(document, at: change.path, in: url), !isSaving else { return }
        if hasChoices { changedOnDisk = true } else { await load() }
    }

    private func resolve(_ conflict: Int, _ resolution: ConflictResolution?) {
        guard !isSaving else { return }
        if resolutions[conflict] != resolution { history.append((conflict, resolutions[conflict])) }
        apply(conflict, resolution)
    }

    private func apply(_ conflict: Int, _ resolution: ConflictResolution?) {
        guard let document else { return }
        current = conflict
        resolutions[conflict] = resolution
        rows = document.rows(resolutions)
    }

    private func undo() {
        guard !isSaving, let last = history.popLast() else { return }
        apply(last.conflict, last.resolution)
        scroll.reveal(row: firstRow(of: current), in: rows)
    }

    private func resolveCurrent(_ resolution: ConflictResolution) {
        resolve(current, resolution)
        scroll.reveal(row: firstRow(of: current), in: rows)
    }

    private func firstRow(of conflict: Int) -> Int {
        rows.first { $0.conflict == conflict }?.id ?? 0
    }

    private func step(_ delta: Int) {
        let open = resolutions.indices.filter { resolutions[$0] == nil }
        // Wraps around, so one unresolved conflict is always found.
        let next = delta > 0
            ? open.first { $0 > current } ?? open.first
            : open.last { $0 < current } ?? open.last
        guard let next else { return }
        current = next
        scroll.jump(toRow: firstRow(of: next), in: rows)
    }

    private func close() {
        guard !isSaving else { return }
        if hasChoices { confirmClose = true } else { onDismiss() }
    }

    private func save() {
        guard let document, unresolvedCount == 0, !isSaving else { return }
        isSaving = true
        saveError = nil
        Task {
            defer { isSaving = false }
            do {
                try await model.saveConflictResolution(document, resolutions: resolutions, for: change)
                onDismiss()
            } catch ConflictEditorError.changedOnDisk {
                changedOnDisk = true
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    private func openMergeTool() {
        Task {
            do {
                try await model.openExternalMergeTool(for: change)
                onDismiss()
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    /// Rows are laid out lazily, so the pane needs the width of its longest line up front.
    private func measuredTextWidth() -> CGFloat {
        let longest = rows.lazy.flatMap { [$0.mine, $0.theirs].compactMap(\.self) }
            .map(\.text).max { $0.utf16.count < $1.utf16.count } ?? ""
        let tabs = longest.replacing("\t", with: "        ")
        return ceil((tabs as NSString).size(withAttributes: [.font: ConflictPaneView.measuringFont]).width)
    }
}
