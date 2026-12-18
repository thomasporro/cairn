import AppKit
import GitCore
import SwiftUI

/// Clone a repository from a URL into a folder; opens it when done (C# `Views/Clone.axaml`).
struct CloneSheet: View {
    var launcher: LauncherModel
    @State var url: String
    var startImmediately = false
    @Environment(\.dismiss) private var dismiss

    /// Parent folder, remembered between clones (Preferences "Default Clone Dir").
    @Bindable private var settings = AppSettings.shared
    private var parentFolder: String {
        get { settings.value.defaultCloneDir }
        nonmutating set { settings.value.defaultCloneDir = newValue }
    }
    @State private var localName = ""
    @State private var extraArgs = ""
    @State private var output: [String] = []
    @State private var isRunning = false
    @State private var errorMessage: String?
    @State private var runningTask: Task<Void, Never>?

    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var urlIsValid: Bool { RemoteCommand.isValidURL(trimmedURL) || FileManager.default.fileExists(atPath: trimmedURL) }
    private var parentExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: parentFolder, isDirectory: &isDir) && isDir.boolValue
    }

    var body: some View {
        SheetShell(
            title: "Clone Repository",
            subtitle: "Download a remote repository and open it in Cairn",
            symbol: "square.and.arrow.down.on.square.fill",
            gridArea: "cloneSheet",
            onCancel: cancel
        ) {
            SheetSection("Repository") {
                SheetRow("Repository URL") {
                    TextField("Repository URL", text: $url, prompt: Text("https://github.com/owner/repo.git"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Parent Folder") {
                    HStack(spacing: Space.sm) {
                        Text(parentFolder)
                            .font(.scaled(.callout).monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(parentFolder)
                            .foregroundStyle(parentExists ? .secondary : SemanticColor.error)
                            .frame(maxWidth: Zoom.pt(168), alignment: .trailing)
                        Button("Choose…", action: chooseFolder)
                            .controlSize(.small)
                            .disabled(isRunning)
                    }
                }

                SheetRowDivider()

                SheetRow("Local Name") {
                    TextField(
                        "Local Name",
                        text: $localName,
                        prompt: Text(CloneCommand.defaultFolderName(for: trimmedURL).isEmpty
                            ? "Optional" : CloneCommand.defaultFolderName(for: trimmedURL))
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: Zoom.pt(248))
                    .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Extra Arguments") {
                    TextField("Extra Arguments", text: $extraArgs, prompt: Text("Optional, e.g. --depth 1"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                        .disabled(isRunning)
                }
            }

            if !output.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(output.joined(separator: "\n"))
                            .font(.scaled(.caption).monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.sm)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(height: Layout.cloneLogHeight)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Surface.hairline))
                    .onChange(of: output.count) { proxy.scrollTo("end") }
                }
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
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
            Button("Clone", action: start)
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning || !urlIsValid || !parentExists)
        }
        .onAppear { if startImmediately { start() } }
        .onDisappear { runningTask?.cancel() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: parentFolder)
        if panel.runModal() == .OK, let picked = panel.url { parentFolder = picked.path }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        errorMessage = nil
        output = []
        let parent = URL(fileURLWithPath: parentFolder)
        let (remote, name, extra) = (trimmedURL, localName.trimmingCharacters(in: .whitespaces), extraArgs)
        runningTask = Task {
            do {
                let folder = try await CloneCommand.clone(url: remote, into: parent, localName: name, extraArgs: extra) { line in
                    Task { @MainActor in output.append(line) }
                }
                isRunning = false
                dismiss()
                launcher.open(folder)
            } catch is CancellationError {
                isRunning = false
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }

    private func cancel() {
        if isRunning {
            runningTask?.cancel()
            isRunning = false
        } else {
            dismiss()
        }
    }
}
