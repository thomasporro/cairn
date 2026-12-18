import GitCore
import SwiftUI

struct CustomActionsSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var actions: [CustomAction] = []
    @State private var selectedID: UUID?
    @State private var isAdding = false
    @State private var draftName = ""
    @State private var draftScope: CustomActionScope = .repository
    @State private var draftExecutable = ""
    @State private var draftArguments = ""
    @State private var draftWaitForExit = true

    private var canAddDraft: Bool {
        !draftName.trimmingCharacters(in: .whitespaces).isEmpty
            && !draftExecutable.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        SheetShell(
            title: "Custom Actions",
            subtitle: "\(actions.count) configured command\(actions.count == 1 ? "" : "s")",
            symbol: "terminal.fill",
            width: Layout.wideSheetWidth,
            gridArea: "customActionSheet",
            onCancel: onDismiss
        ) {
            Button(isAdding ? "Cancel New" : "New Action…") {
                isAdding.toggle()
                if isAdding {
                    draftName = ""
                    draftScope = .repository
                    draftExecutable = ""
                    draftArguments = ""
                    draftWaitForExit = true
                }
            }
            .buttonStyle(.secondaryGlass)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        } content: {
            if isAdding {
                SheetSection("New Action") {
                    SheetRow("Name") {
                        TextField("Name", text: $draftName, prompt: Text("Run Tests"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(280))
                    }

                    SheetRowDivider()

                    SheetRow("Scope") {
                        Picker("Scope", selection: $draftScope) {
                            ForEach(CustomActionScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }

                    SheetRowDivider()

                    SheetRow("Executable") {
                        TextField("Executable", text: $draftExecutable, prompt: Text("/usr/bin/swift"))
                            .labelsHidden()
                            .font(.scaled(.body, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(280))
                    }

                    SheetRowDivider()

                    SheetRow("Arguments") {
                        TextField("Arguments", text: $draftArguments, prompt: Text("test --package-path ${REPO}"))
                            .labelsHidden()
                            .font(.scaled(.body, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(280))
                    }

                    SheetRowDivider()

                    SheetToggleRow(
                        "Wait for command to finish",
                        isOn: $draftWaitForExit
                    )
                }

                HStack {
                    Text("Placeholders: ${REPO}, ${BRANCH}, ${SHA}, ${TAG}, ${REMOTE}, ${FILE}")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Add Action") {
                        let newAction = CustomAction(
                            name: draftName.trimmingCharacters(in: .whitespaces),
                            scope: draftScope,
                            executable: draftExecutable.trimmingCharacters(in: .whitespaces),
                            arguments: draftArguments.trimmingCharacters(in: .whitespaces),
                            waitForExit: draftWaitForExit
                        )
                        actions.append(newAction)
                        model.saveCustomActions(actions)
                        isAdding = false
                    }
                    .zoomedButtonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(!canAddDraft)
                }
            } else if actions.isEmpty {
                ContentUnavailableView(
                    "No Custom Actions",
                    systemImage: "terminal",
                    description: Text("Define shell commands with placeholders like ${REPO}, ${BRANCH}, or ${SHA} to run from menus.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(200))
            } else {
                SheetSection {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                                if index > 0 {
                                    SheetRowDivider()
                                }
                                HStack(spacing: Space.md) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: Space.sm) {
                                            Text(action.name)
                                                .fontWeight(.medium)
                                            Text(action.scope.title)
                                                .font(.scaled(.caption2))
                                                .padding(.horizontal, Space.sm)
                                                .padding(.vertical, 1)
                                                .background(Surface.refFill, in: Capsule())
                                                .foregroundStyle(Palette.accentText)
                                        }
                                        Text("\(action.executable) \(action.arguments)".trimmingCharacters(in: .whitespaces))
                                            .font(.scaled(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    if action.scope == .repository {
                                        Button("Run") {
                                            model.runCustomAction(action, context: model.customActionContext())
                                        }
                                        .zoomedButtonStyle(.borderless)
                                        .controlSize(.small)
                                    }
                                    Button("Delete", role: .destructive) {
                                        actions.removeAll { $0.id == action.id }
                                        model.saveCustomActions(actions)
                                    }
                                    .zoomedButtonStyle(.borderless)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, Space.md)
                                .padding(.vertical, Space.sm)
                            }
                        }
                    }
                    .frame(minHeight: Zoom.pt(200), maxHeight: Zoom.pt(300))
                }
            }
        } footer: {
            Text("Placeholders: ${REPO}, ${BRANCH}, ${SHA}, ${TAG}, ${REMOTE}, ${FILE}")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
                .opacity(isAdding ? 0 : 1)
            Spacer()
            Button("Done") { onDismiss() }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.cancelAction)
        }
        .onAppear {
            actions = model.uiState.customActions
        }
    }
}

struct ExecuteCustomActionSheet: View {
    @Bindable var model: RepoModel
    let action: CustomAction
    let context: CustomActionContext
    let onDismiss: () -> Void

    @State private var isRunning = false
    @State private var output = ""
    @State private var exitCode: Int32?
    @State private var errorMessage: String?

    private var commandPreview: String {
        let expanded = CustomActionRunner.expand(action.arguments, context: context)
        return expanded.isEmpty ? action.executable : "\(action.executable) \(expanded)"
    }

    var body: some View {
        SheetShell(
            title: action.name,
            subtitle: "Run custom shell action in this repository",
            symbol: "terminal.fill",
            gridArea: "executeCustomActionSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            if let exitCode {
                Text("Exit \(exitCode)")
                    .font(.scaled(.caption).monospacedDigit().weight(.semibold))
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(exitCode == 0 ? Surface.refFill : Surface.errorFill, in: Capsule())
                    .foregroundStyle(exitCode == 0 ? Palette.accentText : SemanticColor.error)
            }
        } content: {
            SheetSection("Command") {
                Text("$ \(commandPreview)")
                    .font(.scaled(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
            }

            if !output.isEmpty {
                SheetSection("Output") {
                    ScrollView {
                        Text(output)
                            .font(.scaled(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.md)
                    }
                    .frame(minHeight: Zoom.pt(120), maxHeight: Zoom.pt(240))
                }
            }

            if isRunning {
                SheetProgressStrip(text: "Running…")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button(exitCode == nil ? "Cancel" : "Close", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Run") {
                Task { await execute() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning)
        }
    }

    private func execute() async {
        guard let url = model.url else { return }
        isRunning = true
        errorMessage = nil
        output = ""
        exitCode = nil
        defer { isRunning = false }
        do {
            let result = try await CustomActionRunner.run(action, context: context, in: url)
            exitCode = result.exitCode
            output = result.combinedOutput
            await model.reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
