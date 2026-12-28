import GitCore
import SwiftUI

/// Add Submodule (C# `ViewModels/AddSubmodule.cs`): clone a URL into a folder of this repository.
struct AddSubmoduleSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var remoteURL = ""
    @State private var path = ""
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var defaultPath: String { CloneCommand.defaultFolderName(for: remoteURL) }
    private var targetPath: String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? defaultPath : trimmed
    }

    var body: some View {
        SheetShell(
            title: "Add Submodule",
            subtitle: "Embed another Git repository inside a subfolder",
            symbol: "shippingbox.fill",
            gridArea: "addSubmoduleSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Submodule") {
                SheetRow("URL") {
                    TextField("URL", text: $remoteURL, prompt: Text("https://github.com/org/repo.git"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Path") {
                    TextField("Path", text: $path, prompt: Text(defaultPath.isEmpty ? "vendor/repo" : defaultPath))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Layout.sheetFieldWidth)
                        .disabled(isRunning)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)) }
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(isRunning)
            Button("Add Submodule") { Task { await submit() } }
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(isRunning || !RemoteCommand.isValidURL(remoteURL.trimmingCharacters(in: .whitespaces)) || targetPath.isEmpty)
        }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let (remote, target) = (remoteURL.trimmingCharacters(in: .whitespaces), targetPath)
            try await model.withWatcherSuspended { try await Submodules.add(url: remote, path: target, in: url) }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = "\(error)"
        }
    }
}

/// Remove Submodule (C# `ViewModels/DeleteSubmodule.cs`): `submodule deinit -f`, then `git rm`.
struct RemoveSubmoduleSheet: View {
    @Bindable var model: RepoModel
    let submodule: Submodule
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Remove Submodule",
            subtitle: "Uncommitted work inside the submodule folder will be lost.",
            symbol: "trash.fill",
            tone: .destructive,
            gridArea: "removeSubmoduleSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Submodule") {
                SheetRow("Path") {
                    Text(submodule.path)
                        .font(.scaled(.callout).monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(submodule.path)
                }
                if !submodule.url.isEmpty {
                    SheetRowDivider()
                    SheetRow("URL") {
                        Text(submodule.url)
                            .font(.scaled(.callout).monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(submodule.url)
                    }
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(isRunning)
            Button("Remove Submodule", role: .destructive) { Task { await submit() } }
                .zoomedButtonStyle(.glassProminent)
                .tint(.red)
                .sheetKey(.confirmDeletion)
                .disabled(isRunning)
        }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            try await model.withWatcherSuspended { try await Submodules.remove(path: submodule.path, in: url) }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = "\(error)"
        }
    }
}
