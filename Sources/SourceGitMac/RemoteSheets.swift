import GitCore
import SwiftUI

struct AddRemoteSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var remoteURL = ""
    @State private var fetchImmediately = true
    @State private var fetchWithoutTags = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
        remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationError: String? {
        if !trimmedName.isEmpty {
            if !RemoteCommand.isValidName(trimmedName) {
                return "Remote name may contain letters, numbers, dots, hyphens, and underscores."
            }
            if model.remotes.contains(where: { $0.name == trimmedName }) {
                return "A remote named \"\(trimmedName)\" already exists."
            }
        }
        if !trimmedURL.isEmpty {
            if !RemoteCommand.isValidURL(trimmedURL) {
                return "Enter a valid HTTPS, SSH, git://, or local repository URL."
            }
            if model.remotes.contains(where: { $0.url == trimmedURL }) {
                return "A remote with this URL already exists."
            }
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && !trimmedURL.isEmpty && validationError == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Add Remote")
                .font(.headline)
                .gridProbe("addRemoteTitle", area: "addRemoteSheet")

            Form {
                TextField("Name", text: $name, prompt: Text("upstream"))
                    .disabled(isRunning)

                TextField("URL", text: $remoteURL, prompt: Text("https://github.com/org/repo.git"))
                    .disabled(isRunning)

                Toggle("Fetch immediately", isOn: $fetchImmediately)
                    .disabled(isRunning)

                if fetchImmediately {
                    Toggle("Without tags", isOn: $fetchWithoutTags)
                        .disabled(isRunning)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("addRemoteForm", area: "addRemoteSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("addRemoteError", area: "addRemoteSheet")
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

                Button("Add Remote") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("addRemoteActions", area: "addRemoteSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("addRemoteSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let remoteName = trimmedName
        let urlString = trimmedURL
        let shouldFetch = fetchImmediately
        let noTags = fetchWithoutTags

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RemoteCommand.add(
                        name: remoteName,
                        url: urlString,
                        fetch: shouldFetch,
                        noTags: noTags,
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

struct EditRemoteSheet: View {
    @Bindable var model: RepoModel
    let remote: Remote
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var remoteURL = ""
    @State private var resetPushURL = true
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
        remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationError: String? {
        if !trimmedName.isEmpty {
            if !RemoteCommand.isValidName(trimmedName) {
                return "Remote name may contain letters, numbers, dots, hyphens, and underscores."
            }
            if model.remotes.contains(where: { $0.name != remote.name && $0.name == trimmedName }) {
                return "A remote named \"\(trimmedName)\" already exists."
            }
        }
        if !trimmedURL.isEmpty {
            if !RemoteCommand.isValidURL(trimmedURL) {
                return "Enter a valid HTTPS, SSH, git://, or local repository URL."
            }
            if model.remotes.contains(where: { $0.name != remote.name && $0.url == trimmedURL }) {
                return "A remote with this URL already exists."
            }
        }
        return nil
    }

    private var hasChanges: Bool {
        trimmedName != remote.name || trimmedURL != remote.url || (remote.pushURL != nil && resetPushURL)
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && !trimmedURL.isEmpty && validationError == nil && hasChanges
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Edit Remote")
                .font(.headline)
                .gridProbe("editRemoteTitle", area: "editRemoteSheet")

            Form {
                TextField("Name", text: $name)
                    .disabled(isRunning)

                TextField("URL", text: $remoteURL)
                    .disabled(isRunning)

                if let pushURL = remote.pushURL, !pushURL.isEmpty {
                    Toggle("Reset custom push URL", isOn: $resetPushURL)
                        .disabled(isRunning)
                        .help(pushURL)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("editRemoteForm", area: "editRemoteSheet")

            if let msg = validationError ?? errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("editRemoteError", area: "editRemoteSheet")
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

                Button("Save") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("editRemoteActions", area: "editRemoteSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("editRemoteSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            name = remote.name
            remoteURL = remote.url
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let newName = trimmedName
        let newURL = trimmedURL
        let resetPush = resetPushURL

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RemoteCommand.edit(
                        original: remote,
                        newName: newName,
                        newURL: newURL,
                        resetPushURL: resetPush,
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

struct DeleteRemoteSheet: View {
    @Bindable var model: RepoModel
    let remote: Remote
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Delete Remote")
                .font(.headline)
                .gridProbe("deleteRemoteTitle", area: "deleteRemoteSheet")

            Form {
                LabeledContent("Remote") {
                    Label(remote.name, systemImage: "network")
                        .lineLimit(1)
                }
                LabeledContent("URL") {
                    Text(remote.url)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(remote.url)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("deleteRemoteForm", area: "deleteRemoteSheet")

            Text("Deleting this remote removes its configuration and remote-tracking branches from your local repository.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .gridProbe("deleteRemoteInfo", area: "deleteRemoteSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("deleteRemoteError", area: "deleteRemoteSheet")
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Delete Remote", role: .destructive) {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .tint(SemanticColor.error)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("deleteRemoteActions", area: "deleteRemoteSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("deleteRemoteSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RemoteCommand.delete(name: remote.name, in: url)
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
