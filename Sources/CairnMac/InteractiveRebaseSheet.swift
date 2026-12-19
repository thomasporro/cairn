import GitCore
import SwiftUI

struct InteractiveRebaseSheet: View {
    @Bindable var model: RepoModel
    let baseCommit: Commit
    /// Commits that start out squashed into the oldest of them.
    var squashing: Set<String> = []
    var preset: [String: InteractiveRebaseAction] = [:]
    let onDismiss: () -> Void

    @State private var items: [InteractiveRebaseItem] = []
    @State private var selectedID: String?
    @State private var isLoading = true
    @State private var autoStash = true
    @State private var noVerify = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return items.firstIndex(where: { $0.id == selectedID })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SheetHeader(
                title: "Interactive Rebase",
                subtitle: "Reorder, squash, reword, or drop commits onto \(baseCommit.shortSHA)",
                symbol: "list.bullet.indent"
            ) {
                if let current = model.currentBranch {
                    RefBadgeView(name: current.name, kind: .head)
                }
            }
            .gridProbe("irTitle", area: "interactiveRebaseSheet")

            if isLoading {
                ProgressView("Loading Commits…")
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(220))
                    .gridProbe("irList", area: "interactiveRebaseSheet")
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Commits to Rebase",
                    systemImage: "arrow.triangle.branch",
                    description: Text("There are no non-merge commits between \(baseCommit.shortSHA) and HEAD.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(220))
                .gridProbe("irList", area: "interactiveRebaseSheet")
            } else {
                List(selection: $selectedID) { Group {
                    ForEach(items) { item in
                        rowView(item)
                            .tag(item.id)
                    }
                    .onMove { from, to in
                        items.move(fromOffsets: from, toOffset: to)
                        InteractiveRebaseCommand.normalize(&items)
                    }
                }.zoomedListRows() }
                .listStyle(.inset)
                .frame(minHeight: Zoom.pt(220), maxHeight: Zoom.pt(300))
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Radius.sm).stroke(Surface.hairline, lineWidth: 1))
                .onKeyPress(characters: CharacterSet(charactersIn: "presfdPRESFD")) { press in
                    guard let idx = selectedIndex else { return .ignored }
                    let ch = press.characters.lowercased().first
                    let action: InteractiveRebaseAction? = switch ch {
                    case "p": .pick
                    case "r": .reword
                    case "e": .edit
                    case "s": .squash
                    case "f": .fixup
                    case "d": .drop
                    default: nil
                    }
                    guard let action else { return .ignored }
                    setAction(action, at: idx)
                    return .handled
                }
                .gridProbe("irList", area: "interactiveRebaseSheet")

                HStack(spacing: Space.sm) {
                    Text("Shortcuts: P Pick · R Reword · E Edit · S Squash · F Fixup · D Drop · Drag to reorder")
                        .font(.scaled(.caption2))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let idx = selectedIndex {
                        Button {
                            moveItem(at: idx, by: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }
                        .zoomedButtonStyle(.borderless)
                        .controlSize(.small)
                        .disabled(idx == 0)
                        .help("Move commit up")
                        .accessibilityLabel("Move commit up")

                        Button {
                            moveItem(at: idx, by: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }
                        .zoomedButtonStyle(.borderless)
                        .controlSize(.small)
                        .disabled(idx >= items.count - 1)
                        .help("Move commit down")
                        .accessibilityLabel("Move commit down")
                    }
                }
                .gridProbe("irHint", area: "interactiveRebaseSheet")

                if let idx = selectedIndex, items[idx].action == .reword || items[idx].action == .edit {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Commit Message (\(items[idx].commit.shortSHA))")
                            .font(.scaled(.caption).weight(.medium))
                            .foregroundStyle(.secondary)
                        TextEditor(text: Binding(
                            get: { items[idx].fullMessage },
                            set: { items[idx].fullMessage = $0 }
                        ))
                        .font(.scaled(.body).monospaced())
                        .frame(height: Zoom.pt(68))
                        .padding(Space.xs)
                        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Radius.sm).stroke(Surface.hairline, lineWidth: 1))
                    }
                    .gridProbe("irMessageEditor", area: "interactiveRebaseSheet")
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }

            HStack(spacing: Space.md) {
                Toggle("Auto-stash", isOn: $autoStash)
                    .toggleStyle(.checkbox)
                    .disabled(isRunning)
                Toggle("Bypass hooks", isOn: $noVerify)
                    .toggleStyle(.checkbox)
                    .disabled(isRunning)

                Spacer()

                if isRunning {
                    ProgressView()
                        .controlSize(Zoom.controlSize(.small))
                }

                GlassEffectContainer(spacing: Space.sm) {
                    HStack(spacing: Space.sm) {
                        Button("Cancel", role: .cancel) {
                            onDismiss()
                        }
                        .buttonStyle(.secondaryGlass)
                        .keyboardShortcut(.cancelAction)
                        .disabled(isRunning)

                        Button("Start Rebase") {
                            submit()
                        }
                        .zoomedButtonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isRunning || isLoading || items.isEmpty)
                    }
                }
                .buttonBorderShape(.capsule)
            }
            .gridProbe("irActions", area: "interactiveRebaseSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .gridArea("interactiveRebaseSheet", inset: Space.margin)
        .noInitialFocus()
        .task {
            guard let url = model.url else {
                isLoading = false
                return
            }
            do {
                var loaded = try await InteractiveRebaseCommand.loadCommits(
                    onto: baseCommit.sha, autosquash: squashing.isEmpty && preset.isEmpty, in: url
                )
                if !squashing.isEmpty { InteractiveRebaseCommand.squash(squashing, in: &loaded) }
                if !preset.isEmpty { InteractiveRebaseCommand.apply(preset, in: &loaded) }
                items = loaded
                selectedID = preset.keys.first.flatMap { id in loaded.first { $0.id == id }?.id } ?? loaded.first?.id
                isLoading = false
            } catch {
                errorMessage = "\(error)"
                isLoading = false
            }
        }
    }

    private func rowView(_ item: InteractiveRebaseItem) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "line.3.horizontal")
                .font(.scaled(.caption2))
                .foregroundStyle(.tertiary)

            Text("#\(item.originalOrder)")
                .font(.scaled(.caption).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: Zoom.pt(24), alignment: .trailing)

            Menu {
                ForEach(InteractiveRebaseAction.allCases) { action in
                    Button("\(action.title) (\(String(action.shortcutKey).uppercased()))") {
                        if let idx = items.firstIndex(where: { $0.id == item.id }) {
                            setAction(action, at: idx)
                        }
                    }
                    .disabled((action == .squash || action == .fixup) && !item.canSquashOrFixup)
                }
            } label: {
                Text(item.action.title)
                    .font(.scaled(.caption).weight(.semibold))
                    .frame(width: Zoom.pt(60))
                    .padding(.vertical, 2)
                    .foregroundStyle(actionColor(for: item.action))
                    .background(SemanticColor.badgeFill(for: actionColor(for: item.action)), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Text(item.subject)
                .font(.scaled(.callout))
                .strikethrough(item.action == .drop)
                .foregroundStyle(item.action == .drop ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            Text(item.commit.shortSHA)
                .font(.scaled(.caption).monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Space.xs)
    }

    private func actionColor(for action: InteractiveRebaseAction) -> Color {
        switch action {
        case .pick: SemanticColor.added
        case .reword: Palette.accentText
        case .edit: SemanticColor.modified
        case .squash: SemanticColor.renamed
        case .fixup: SemanticColor.untracked
        case .drop: SemanticColor.deleted
        }
    }

    private func setAction(_ action: InteractiveRebaseAction, at index: Int) {
        if (action == .squash || action == .fixup) && !items[index].canSquashOrFixup {
            return
        }
        items[index].action = action
        InteractiveRebaseCommand.normalize(&items)
    }

    private func moveItem(at index: Int, by delta: Int) {
        let dest = index + delta
        guard dest >= 0, dest < items.count else { return }
        items.swapAt(index, dest)
        InteractiveRebaseCommand.normalize(&items)
    }

    private func submit() {
        guard let url = model.url, !isRunning, !items.isEmpty else { return }
        isRunning = true
        errorMessage = nil

        let jobs = InteractiveRebaseCommand.buildJobs(from: items)
        let stash = autoStash
        let bypass = noVerify
        let baseSHA = baseCommit.sha

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await InteractiveRebaseCommand.start(
                        onto: baseSHA,
                        jobs: jobs,
                        autoStash: stash,
                        noVerify: bypass,
                        in: url
                    )
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if InProgressCommand.detect(in: url)?.operation == .rebase {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}
