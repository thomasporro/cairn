import GitCore
import SwiftUI

/// Commit message editor and Commit button under the file lists. Its own view, so typing a message
/// doesn't rebuild the lists.
struct CommitBox: View {
    @Bindable var model: RepoModel
    let focus: FocusState<LocalChangesView.FocusList?>.Binding

    private var signingTooltip: String {
        let format = model.signingConfig.format.displayName
        if model.signingConfig.signingKey.isEmpty {
            return "Commits are signed automatically with \(format) (commit.gpgsign = true)"
        }
        return "Commits are signed automatically with \(format) key \(model.signingConfig.signingKey)"
    }

    var body: some View {
        let subjectLen = CommitCommand.subjectLength(of: model.commitMessage)
        let overGuide = subjectLen > CommitCommand.subjectGuideLength

        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text("Commit message")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.activeSheet = .conventionalCommit
                } label: {
                    Image(systemName: "text.badge.checkmark")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Build conventional commit message")
                .accessibilityLabel("Conventional Commit Builder")
                if !model.uiState.commitTemplates.isEmpty {
                    Menu("Templates") {
                        ForEach(model.uiState.commitTemplates) { template in
                            Button(template.name) {
                                model.commitMessage = template.apply(
                                    branch: model.currentBranch?.name ?? "",
                                    files: model.staged.map(\.path)
                                )
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.caption)
                    .help("Fill the message from a commit template (Settings > Repositories)")
                }
                Text("\(subjectLen)/\(CommitCommand.subjectGuideLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(overGuide ? SemanticColor.warning : .secondary)
                    .help("Recommended subject line length is \(CommitCommand.subjectGuideLength) characters")
            }
            .gridProbe("commitHeader", area: "commitBox")

            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.commitMessage)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: Layout.commitEditorMinHeight, maxHeight: Layout.commitEditorMaxHeight)
                    .scrollContentBackground(.hidden)
                    .padding(Space.xs)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .strokeBorder(overGuide ? SemanticColor.warning : Surface.hairline, lineWidth: 1)
                    )
                    .focused(focus, equals: .commitMessage)
                    .accessibilityLabel("Commit message")
                    .onChange(of: model.commitMessage) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            model.commitValidationError = nil
                        }
                    }
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.command) {
                            Task { await model.requestCommit() }
                            return .handled
                        }
                        return .ignored
                    }

                if model.commitMessage.isEmpty {
                    Text("Commit message")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .allowsHitTesting(false)
                }
            }
            .gridProbe("commitEditor", area: "commitBox")

            if let validationError = model.commitValidationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(SemanticColor.error)
                    .gridProbe("commitError", area: "commitBox")
            }

            HStack(spacing: Space.sm) {
                Toggle("Amend", isOn: Binding(
                    get: { model.useAmend },
                    set: { enabled in Task { await model.setAmend(enabled) } }
                ))
                .toggleStyle(.checkbox)
                .help("Replace the last commit. Staged shows everything it will contain.")

                if model.signingConfig.isEnabled {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                        Text(model.signingConfig.format.displayName)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(SemanticColor.added)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 2)
                    .background(SemanticColor.badgeFill(for: SemanticColor.added), in: Capsule())
                    .help(signingTooltip)
                    .accessibilityLabel("Commit signing enabled using \(model.signingConfig.format.displayName)")
                }

                Spacer()

                if model.isCommitting {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Commit") {
                    Task { await model.requestCommit() }
                }
                .buttonStyle(.glassProminent)
                .disabled(model.isCommitting)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Commit staged changes (⌘↩)")
            }
            .gridProbe("commitActions", area: "commitBox")
        }
        .padding(Space.md)
        .background(.bar)
        .gridArea("commitBox", inset: Space.md)
    }
}
