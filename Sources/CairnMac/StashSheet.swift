import GitCore
import SwiftUI

struct StashSheet: View {
    @Bindable var model: RepoModel
    let selectedChanges: [LocalChange]?
    let onDismiss: () -> Void

    @State private var message = ""
    @State private var afterMode: StashAfterMode = .discard
    @State private var onlyStaged = false
    @State private var includeUntracked = true
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var hasSelectedFiles: Bool {
        if let selectedChanges { return !selectedChanges.isEmpty }
        return false
    }

    private var validationError: String? {
        if !hasSelectedFiles && onlyStaged && !model.localChanges.contains(where: \.isStaged) {
            return "There are no staged changes to stash."
        }
        if !hasSelectedFiles && model.localChanges.isEmpty {
            return "There are no local changes to stash."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && validationError == nil
    }

    var body: some View {
        SheetShell(
            title: hasSelectedFiles ? "Stash Selected Files" : "Stash Changes",
            subtitle: "Temporarily shelve uncommitted work for later",
            symbol: "tray.and.arrow.down.fill",
            gridArea: "stashSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Stash") {
                if let selectedChanges, !selectedChanges.isEmpty {
                    SheetRow("Files") {
                        Text("\(selectedChanges.count) \(selectedChanges.count == 1 ? "file" : "files") selected")
                            .foregroundStyle(.secondary)
                    }
                    SheetRowDivider()
                }

                SheetRow("After Stashing") {
                    Picker("After Stashing", selection: $afterMode) {
                        ForEach(StashAfterMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Message") {
                    TextField("Message", text: $message, prompt: Text("Optional stash description"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(240))
                        .disabled(isRunning)
                }
            }

            if !hasSelectedFiles {
                SheetSection("Options") {
                    SheetToggleRow(
                        "Only staged changes",
                        subtitle: "Stash only changes currently in the index (--staged)",
                        isOn: $onlyStaged,
                        disabled: isRunning
                    )

                    if !onlyStaged {
                        SheetRowDivider()
                        SheetToggleRow(
                            "Include untracked files",
                            subtitle: "Also save new untracked files (--include-untracked)",
                            isOn: $includeUntracked,
                            disabled: isRunning
                        )
                    }
                }
            }

            if let msg = validationError ?? errorMessage {
                SheetBanner(kind: .error, message: msg)
            }
        } footer: {
            if isRunning {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
            }
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)
            .disabled(isRunning)

            Button("Stash") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .sheetKey(.confirmSheet)
            .disabled(!canSubmit)
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let msg = message
        let untracked = includeUntracked
        let stagedOnly = onlyStaged
        let mode = afterMode
        let paths = selectedChanges?.map(\.path)

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await StashCommand.push(
                        message: msg,
                        includeUntracked: untracked,
                        onlyStaged: stagedOnly,
                        afterMode: mode,
                        selectedPaths: paths,
                        in: url
                    )
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}

struct ApplyStashSheet: View {
    @Bindable var model: RepoModel
    let stash: Stash
    let onDismiss: () -> Void

    @State private var restoreIndex = true
    @State private var dropAfterApply = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Apply Stash",
            subtitle: "Reapply saved changes to your working tree",
            symbol: "tray.and.arrow.up.fill",
            gridArea: "applyStashSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Stash") {
                SheetRow("Message") {
                    Text(stash.subject.isEmpty ? stash.name : stash.subject)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                SheetRowDivider()

                SheetRow("Reference") {
                    RefBadgeView(name: stash.name, kind: .stash)
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Restore index",
                    subtitle: "Restore previously staged changes to the index (--index)",
                    isOn: $restoreIndex,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Drop after applying",
                    isOn: $dropAfterApply,
                    disabled: isRunning
                )
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
            }
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)
            .disabled(isRunning)

            Button("Apply") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .sheetKey(.confirmSheet)
            .disabled(isRunning)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        let shouldRestoreIndex = restoreIndex
        let shouldDrop = dropAfterApply

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await StashCommand.apply(name: stash.sha, restoreIndex: shouldRestoreIndex, in: url)
                    if shouldDrop {
                        try await StashCommand.drop([stash], in: url)
                    }
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}

struct DropStashSheet: View {
    @Bindable var model: RepoModel
    let stash: Stash
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Drop Stash",
            subtitle: "Dropping this stash permanently removes it.",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "dropStashSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Stash") {
                SheetRow("Message") {
                    Text(stash.subject.isEmpty ? stash.name : stash.subject)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }

                SheetRowDivider()

                SheetRow("Reference") {
                    RefBadgeView(name: stash.name, kind: .stash)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)
            .disabled(isRunning)

            Button("Drop", role: .destructive) {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(.red)
            .sheetKey(.confirmDeletion)
            .disabled(isRunning)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await StashCommand.drop([stash], in: url)
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}

struct ClearStashesSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Clear All Stashes?",
            subtitle: "Permanently deletes all \(model.stashes.count) stashes. This can’t be undone.",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "clearStashesSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .sheetKey(.cancelSheet)
            .disabled(isRunning)

            Button("Clear All", role: .destructive) {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(.red)
            .sheetKey(.confirmDeletion)
            .disabled(isRunning)
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await StashCommand.clear(in: url)
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}
