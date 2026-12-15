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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                Text("Custom Actions")
                    .font(.headline)
                Text("\(actions.count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.countFill, in: Capsule())
                Spacer()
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
                .controlSize(.small)
            }
            .gridProbe("customActionsHeader", area: "customActionSheet")

            if isAdding {
                Form {
                    TextField("Name", text: $draftName, prompt: Text("Run Tests"))
                    Picker("Scope", selection: $draftScope) {
                        ForEach(CustomActionScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    TextField("Executable", text: $draftExecutable, prompt: Text("/usr/bin/swift"))
                        .font(.system(.body, design: .monospaced))
                    TextField("Arguments", text: $draftArguments, prompt: Text("test --package-path ${REPO}"))
                        .font(.system(.body, design: .monospaced))
                    Toggle("Wait for command to finish", isOn: $draftWaitForExit)
                }
                .formStyle(.grouped)
                .fitsContent()

                HStack {
                    Text("Placeholders: ${REPO}, ${BRANCH}, ${SHA}, ${TAG}, ${REMOTE}, ${FILE}")
                        .font(.caption)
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
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canAddDraft)
                }
            } else if actions.isEmpty {
                ContentUnavailableView(
                    "No Custom Actions",
                    systemImage: "terminal",
                    description: Text("Define shell commands with placeholders like ${REPO}, ${BRANCH}, or ${SHA} to run from menus.")
                )
                .frame(maxWidth: .infinity, minHeight: 200)
                .gridProbe("customActionsList", area: "customActionSheet")
            } else {
                List(actions, selection: $selectedID) { action in
                    HStack(spacing: Space.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Space.sm) {
                                Text(action.name)
                                    .fontWeight(.medium)
                                Text(action.scope.title)
                                    .font(.caption2)
                                    .padding(.horizontal, Space.sm)
                                    .padding(.vertical, 1)
                                    .background(Surface.refFill, in: Capsule())
                                    .foregroundStyle(Palette.accentText)
                            }
                            Text("\(action.executable) \(action.arguments)".trimmingCharacters(in: .whitespaces))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if action.scope == .repository {
                            Button("Run") {
                                model.runCustomAction(action, context: model.customActionContext())
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                        Button("Delete", role: .destructive) {
                            actions.removeAll { $0.id == action.id }
                            model.saveCustomActions(actions)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    }
                    .padding(.vertical, Space.xs)
                    .tag(action.id)
                }
                .listStyle(.inset)
                .frame(minHeight: 200, maxHeight: 300)
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(Surface.hairline, lineWidth: 1))
                .gridProbe("customActionsList", area: "customActionSheet")
            }

            HStack {
                Text("Placeholders: ${REPO}, ${BRANCH}, ${SHA}, ${TAG}, ${REMOTE}, ${FILE}")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .opacity(isAdding ? 0 : 1)
                Spacer()
                Button("Done") { onDismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .gridProbe("customActionsFooter", area: "customActionSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .noInitialFocus()
        .gridArea("customActionSheet", inset: Space.margin)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                Text(action.name)
                    .font(.headline)
                Spacer()
                if let exitCode {
                    Text("Exit \(exitCode)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .background(exitCode == 0 ? Surface.refFill : Surface.errorFill, in: Capsule())
                        .foregroundStyle(exitCode == 0 ? Palette.accentText : SemanticColor.error)
                }
            }

            Text("$ \(commandPreview)")
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).stroke(Surface.hairline, lineWidth: 1))

            if !output.isEmpty {
                ScrollView {
                    Text(output)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.sm)
                }
                .frame(minHeight: 120, maxHeight: 240)
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).stroke(Surface.hairline, lineWidth: 1))
            }

            if let errorMessage {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.errorFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }

            HStack {
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text("Running…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(exitCode == nil ? "Cancel" : "Close") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Run") {
                    Task { await execute() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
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
