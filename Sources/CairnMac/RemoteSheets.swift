import GitCore
import SwiftUI

/// Form row for the key file of an SSH remote (C# `AddRemote.SSHKey`).
private struct SSHKeyRow: View {
    @Binding var path: String
    var disabled: Bool = false

    var body: some View {
        SheetRow("SSH Key") {
            HStack(spacing: Space.sm) {
                TextField("SSH Key", text: $path, prompt: Text("Use default key"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .help(path)
                    .disabled(disabled)
                Button("Choose…", action: choose)
                    .tint(nil)
                    .controlSize(.small)
                    .disabled(disabled)
                    .help("Choose a private key file")
            }
            .frame(width: Layout.sheetFieldWidth)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }
}

struct AddRemoteSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var name = ""
    @State private var remoteURL = ""
    @State private var sshKey = ""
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
        if RemoteCommand.isSSH(trimmedURL), !RemoteCommand.isValidSSHKey(sshKey) {
            return "No SSH key at this path."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && !trimmedURL.isEmpty && validationError == nil
    }

    var body: some View {
        SheetShell(
            title: "Add Remote",
            subtitle: "Connect another Git server to this repository",
            symbol: "network",
            gridArea: "addRemoteSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Remote Details") {
                SheetRow("Name") {
                    TextField("Name", text: $name, prompt: Text("upstream"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("URL") {
                    TextField("URL", text: $remoteURL, prompt: Text("https://github.com/org/repo.git"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }

                if RemoteCommand.isSSH(trimmedURL) {
                    SheetRowDivider()
                    SSHKeyRow(path: $sshKey, disabled: isRunning)
                }
            }

            SheetSection("Options") {
                SheetToggleRow(
                    "Fetch immediately",
                    isOn: $fetchImmediately,
                    disabled: isRunning
                )

                if fetchImmediately {
                    SheetRowDivider()
                    SheetToggleRow(
                        "Without tags",
                        isOn: $fetchWithoutTags,
                        disabled: isRunning
                    )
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

            Button("Add Remote") {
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

        let remoteName = trimmedName
        let urlString = trimmedURL
        let shouldFetch = fetchImmediately
        let noTags = fetchWithoutTags
        let key = RemoteCommand.isSSH(urlString) ? sshKey : ""

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RemoteCommand.add(
                        name: remoteName,
                        url: urlString,
                        fetch: shouldFetch,
                        noTags: noTags,
                        sshKey: key,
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
    @State private var sshKey = ""
    /// nil until read from git config.
    @State private var storedSSHKey: String?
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
        if RemoteCommand.isSSH(trimmedURL), !RemoteCommand.isValidSSHKey(sshKey) {
            return "No SSH key at this path."
        }
        return nil
    }

    /// The key to write, or nil when it stays as it is. Other URLs can't use one, so it is removed.
    private var changedSSHKey: String? {
        guard let storedSSHKey else { return nil }
        let key = RemoteCommand.isSSH(trimmedURL) ? sshKey.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return key == storedSSHKey ? nil : key
    }

    private var hasChanges: Bool {
        trimmedName != remote.name || trimmedURL != remote.url || (remote.pushURL != nil && resetPushURL)
            || changedSSHKey != nil
    }

    private var canSubmit: Bool {
        !isRunning && !trimmedName.isEmpty && !trimmedURL.isEmpty && validationError == nil && hasChanges
    }

    var body: some View {
        SheetShell(
            title: "Edit Remote",
            subtitle: "Update the name, URL, or SSH key for “\(remote.name)”",
            symbol: "pencil",
            gridArea: "editRemoteSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Remote Details") {
                SheetRow("Name") {
                    TextField("Name", text: $name)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("URL") {
                    TextField("URL", text: $remoteURL)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }

                if RemoteCommand.isSSH(trimmedURL) {
                    SheetRowDivider()
                    SSHKeyRow(path: $sshKey, disabled: isRunning || storedSSHKey == nil)
                }

                if let pushURL = remote.pushURL, !pushURL.isEmpty {
                    SheetRowDivider()
                    SheetToggleRow(
                        "Reset custom push URL",
                        subtitle: pushURL,
                        isOn: $resetPushURL,
                        disabled: isRunning
                    )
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

            Button("Save") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .sheetKey(.confirmSheet)
            .disabled(!canSubmit)
        }
        .onAppear {
            name = remote.name
            remoteURL = remote.url
        }
        .task {
            guard let url = model.url else { return }
            sshKey = await RemoteCommand.sshKey(for: remote.name, in: url)
            storedSSHKey = sshKey
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let newName = trimmedName
        let newURL = trimmedURL
        let resetPush = resetPushURL
        let newSSHKey = changedSSHKey

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RemoteCommand.edit(
                        original: remote,
                        newName: newName,
                        newURL: newURL,
                        resetPushURL: resetPush,
                        sshKey: newSSHKey,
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
        SheetShell(
            title: "Delete Remote",
            subtitle: "Remove configuration and remote-tracking branches locally",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "deleteRemoteSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Remote") {
                SheetRow("Name") {
                    Label(remote.name, systemImage: "network")
                        .font(.scaled(.body).weight(.medium))
                        .lineLimit(1)
                }

                SheetRowDivider()

                SheetRow("URL") {
                    Text(remote.url)
                        .font(.scaled(.callout).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(remote.url)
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

            Button("Delete Remote", role: .destructive) {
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
