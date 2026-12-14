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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Add Submodule")
                .font(.headline)
                .gridProbe("title", area: "addSubmoduleSheet")

            Form {
                TextField("URL", text: $remoteURL, prompt: Text("https://github.com/org/repo.git"))
                TextField("Path", text: $path, prompt: Text(defaultPath.isEmpty ? "vendor/repo" : defaultPath))
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("form", area: "addSubmoduleSheet")
            .disabled(isRunning)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(SemanticColor.error)
            }

            HStack(spacing: Space.sm) {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Add Submodule") { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning || !RemoteCommand.isValidURL(remoteURL.trimmingCharacters(in: .whitespaces)) || targetPath.isEmpty)
            }
            .gridProbe("actions", area: "addSubmoduleSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("addSubmoduleSheet", inset: Space.margin)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Remove Submodule")
                .font(.headline)
                .gridProbe("title", area: "removeSubmoduleSheet")

            Form {
                LabeledContent("Path") { Text(submodule.path).lineLimit(1).truncationMode(.middle) }
                if !submodule.url.isEmpty {
                    LabeledContent("URL") {
                        Text(submodule.url).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(submodule.url)
                    }
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("form", area: "removeSubmoduleSheet")

            Text("The submodule folder and its entry in .gitmodules are removed and staged. Uncommitted work inside it is lost.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(SemanticColor.error)
            }

            HStack(spacing: Space.sm) {
                Spacer()
                Button("Cancel", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Remove Submodule", role: .destructive) { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .tint(SemanticColor.error)
                    .disabled(isRunning)
            }
            .gridProbe("actions", area: "removeSubmoduleSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("removeSubmoduleSheet", inset: Space.margin)
        .noInitialFocus()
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
