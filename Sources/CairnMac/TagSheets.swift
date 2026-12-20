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
        SheetShell(
            title: "Create Tag",
            subtitle: "Mark this commit with a named release or milestone",
            symbol: "tag.fill",
            gridArea: "createTagSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Tag") {
                SheetRow("Based On") {
                    HStack(spacing: Space.sm) {
                        Text(commit.shortSHA)
                            .font(.scaled(.callout, design: .monospaced))
                            .foregroundStyle(Palette.accentText)
                        Text(commit.subject)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(commit.subject)
                    }
                }

                SheetRowDivider()

                SheetRow("Name") {
                    TextField("Name", text: $name, prompt: Text("v1.0.0"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(240))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Annotated tag",
                    subtitle: "Store tagger metadata and an optional message",
                    isOn: $isAnnotated,
                    disabled: isRunning
                )

                if isAnnotated {
                    SheetRowDivider()
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Message")
                            .font(.scaled(.caption).weight(.medium))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $message)
                            .font(.scaled(.body, design: .monospaced))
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
                    .padding(Space.md)
                }
            }

            if let msg = validationError ?? errorMessage {
                SheetBanner(kind: .error, message: msg)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)

            Button("Create") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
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
        SheetShell(
            title: "Push Tag",
            subtitle: "Publish this tag to a remote repository",
            symbol: "arrow.up.circle.fill",
            gridArea: "pushTagSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Destination") {
                SheetRow("Tag") {
                    RefBadgeView(name: tag.name, kind: .tag)
                }

                SheetRowDivider()

                SheetRow("Remote") {
                    Picker("Remote", selection: $selectedRemote) {
                        ForEach(model.remotes) { remote in
                            Text(remote.name).tag(remote.name)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(isRunning || model.remotes.isEmpty)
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
            .keyboardShortcut(.cancelAction)

            Button("Push") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning || selectedRemote.isEmpty)
        }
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
        SheetShell(
            title: "Delete Tag",
            subtitle: "Remove this tag from your local repository",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "deleteTagSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Tag") {
                SheetRow("Target") {
                    RefBadgeView(name: tag.name, kind: .tag)
                }

                if !model.remotes.isEmpty {
                    SheetRowDivider()
                    SheetToggleRow(
                        "Also delete from all remotes",
                        isOn: $deleteFromRemotes,
                        disabled: isRunning
                    )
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
            .keyboardShortcut(.cancelAction)

            Button("Delete", role: .destructive) {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .tint(.red)
            .disabled(isRunning)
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
                model.removeHistoryFilter(pattern: tag.name, type: .tag)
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
