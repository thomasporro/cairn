import GitCore
import SwiftUI

struct CreateTagSheet: View {
    @Bindable var model: RepoModel
    let commit: Commit
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var isAnnotated = true
    @State private var message = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationError: String? {
        guard !trimmedName.isEmpty else { return nil }
        if !RefName.isValidTagName(trimmedName) {
            return "Invalid tag name format."
        }
        if model.tags.contains(where: { $0.name == trimmedName }) {
            return "A tag named \"\(trimmedName)\" already exists."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && validationError == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Create Tag")
                .font(.headline)
                .gridProbe("createTagTitle", area: "createTagSheet")

            Form {
                LabeledContent("Based On") {
                    Label("\(commit.shortSHA) \(commit.subject)", systemImage: "circle.fill")
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                TextField("Name", text: $name, prompt: Text("v1.0.0"))
                    .disabled(isRunning)

                Toggle("Annotated tag", isOn: $isAnnotated)
                    .disabled(isRunning)

                if isAnnotated {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Message")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $message)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: Layout.commitEditorMinHeight, maxHeight: Layout.commitEditorMaxHeight)
                            .scrollContentBackground(.hidden)
                            .padding(Space.xs)
                            .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .strokeBorder(Surface.hairline, lineWidth: 1)
                            )
                            .disabled(isRunning)
                    }
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("createTagForm", area: "createTagSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("createTagError", area: "createTagSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Create") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("createTagActions", area: "createTagSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("createTagSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let tagName = trimmedName
        let annotated = isAnnotated
        let msg = message

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await TagCommand.create(
                        name: tagName,
                        basedOn: commit.sha,
                        annotated: annotated,
                        message: msg,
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

struct PushTagSheet: View {
    @Bindable var model: RepoModel
    let tag: Tag
    let onDismiss: () -> Void

    @State private var selectedRemote = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Push Tag")
                .font(.headline)
                .gridProbe("pushTagTitle", area: "pushTagSheet")

            Form {
                LabeledContent("Tag") {
                    Label(tag.name, systemImage: "tag")
                        .fontWeight(.medium)
                }
                Picker("Remote", selection: $selectedRemote) {
                    ForEach(model.remotes) { remote in
                        Text(remote.name).tag(remote.name)
                    }
                }
                .disabled(isRunning || model.remotes.isEmpty)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("pushTagForm", area: "pushTagSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("pushTagError", area: "pushTagSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Push") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || selectedRemote.isEmpty)
            }
            .gridProbe("pushTagActions", area: "pushTagSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("pushTagSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if selectedRemote.isEmpty {
                selectedRemote = model.defaultRemoteName
            }
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning, !selectedRemote.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        let remote = selectedRemote

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await TagCommand.push(name: tag.name, to: remote, in: url)
                }
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}

struct DeleteTagSheet: View {
    @Bindable var model: RepoModel
    let tag: Tag
    let onDismiss: () -> Void

    @State private var deleteFromRemotes = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Delete Tag")
                .font(.headline)
                .gridProbe("deleteTagTitle", area: "deleteTagSheet")

            Form {
                LabeledContent("Tag") {
                    Label(tag.name, systemImage: "tag")
                        .fontWeight(.medium)
                }
                if !model.remotes.isEmpty {
                    Toggle("Also delete from all remotes", isOn: $deleteFromRemotes)
                        .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("deleteTagForm", area: "deleteTagSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("deleteTagError", area: "deleteTagSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Delete", role: .destructive) {
                    submit()
                }
                .disabled(isRunning)

                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .gridProbe("deleteTagActions", area: "deleteTagSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("deleteTagSheet", inset: Space.margin)
        .noInitialFocus()
        .onExitCommand {
            onDismiss()
        }
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        let remotes = deleteFromRemotes ? model.remotes.map(\.name) : []

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await TagCommand.delete(name: tag.name, fromRemotes: remotes, in: url)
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
