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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(hasSelectedFiles ? "Stash Selected Files" : "Stash Changes")
                .font(.headline)
                .gridProbe("stashTitle", area: "stashSheet")

            Form {
                if let selectedChanges, !selectedChanges.isEmpty {
                    LabeledContent("Files") {
                        Text("\(selectedChanges.count) \(selectedChanges.count == 1 ? "file" : "files") selected")
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("After Stashing", selection: $afterMode) {
                    ForEach(StashAfterMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(isRunning)

                TextField("Message", text: $message, prompt: Text("Optional stash description"))
                    .disabled(isRunning)

                if !hasSelectedFiles {
                    Toggle("Only staged changes", isOn: $onlyStaged)
                        .disabled(isRunning)
                        .help("Stash only changes currently in the index (--staged)")

                    if !onlyStaged {
                        Toggle("Include untracked files", isOn: $includeUntracked)
                            .disabled(isRunning)
                            .help("Include untracked files in the stash (--include-untracked)")
                    }
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("stashForm", area: "stashSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("stashError", area: "stashSheet")
            }

            HStack(spacing: Space.sm) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Stash") {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("stashActions", area: "stashSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("stashSheet", inset: Space.margin)
        .noInitialFocus()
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Apply Stash")
                .font(.headline)
                .gridProbe("applyStashTitle", area: "applyStashSheet")

            Form {
                LabeledContent("Stash") {
                    VStack(alignment: .trailing, spacing: Space.xs) {
                        Text(stash.subject.isEmpty ? stash.name : stash.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(stash.name)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Restore index", isOn: $restoreIndex)
                    .disabled(isRunning)
                    .help("Restore previously staged changes to the index (--index)")

                Toggle("Drop after applying", isOn: $dropAfterApply)
                    .disabled(isRunning)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("applyStashForm", area: "applyStashSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("applyStashError", area: "applyStashSheet")
            }

            HStack(spacing: Space.sm) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Apply") {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("applyStashActions", area: "applyStashSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("applyStashSheet", inset: Space.margin)
        .noInitialFocus()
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
                    try await StashCommand.apply(name: stash.name, restoreIndex: shouldRestoreIndex, in: url)
                    if shouldDrop {
                        try await StashCommand.drop(name: stash.name, in: url)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Drop Stash")
                .font(.headline)
                .gridProbe("dropStashTitle", area: "dropStashSheet")

            Form {
                LabeledContent("Stash") {
                    Text(stash.subject.isEmpty ? stash.name : stash.subject)
                        .lineLimit(2)
                }
                LabeledContent("Reference") {
                    Text(stash.name)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("dropStashForm", area: "dropStashSheet")

            Text("Dropping this stash permanently removes it. You can't undo this action.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Drop", role: .destructive) {
                    submit()
                }
                .buttonStyle(.glassProminent)
                .tint(SemanticColor.error)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("dropStashActions", area: "dropStashSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("dropStashSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await StashCommand.drop(name: stash.name, in: url)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(SemanticColor.warning)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Clear All Stashes?")
                        .font(.headline)
                    Text("This permanently deletes all \(model.stashes.count) stashes in this repository. You can't undo this action.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .gridProbe("clearStashesHeader", area: "clearStashesSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Clear All", role: .destructive) {
                    submit()
                }
                .disabled(isRunning)

                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            }
            .gridProbe("clearStashesActions", area: "clearStashesSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("clearStashesSheet", inset: Space.margin)
        .noInitialFocus()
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
