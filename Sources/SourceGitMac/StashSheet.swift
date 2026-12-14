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
        if !hasSelectedFiles && onlyStaged && model.staged.isEmpty {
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
                .buttonStyle(.borderedProminent)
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
