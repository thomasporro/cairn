import AppKit
import GitCore
import SwiftUI

/// Commit message editor and Commit button under the file lists. Its own view, so typing a message
/// doesn't rebuild the lists.
struct CommitBox: View {
    @Bindable var model: RepoModel
    let focus: FocusState<LocalChangesView.FocusList?>.Binding
    @State private var editor = CommitEditorLocator.Anchor()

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
            HStack(spacing: Space.sm) {
                Text("Commit Message")
                    .font(.scaled(.headline))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if subjectLen > 0 {
                    Text("\(subjectLen)/\(CommitCommand.subjectGuideLength)")
                        .font(.scaled(.callout).monospacedDigit())
                        .foregroundStyle(overGuide ? SemanticColor.warning : .secondary)
                        .fixedSize()
                        .help("Recommended subject line length is \(CommitCommand.subjectGuideLength) characters")
                }
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    Button("Conventional Commit Builder", systemImage: "text.badge.checkmark") {
                        model.activeSheet = .conventionalCommit
                    }
                    .buttonStyle(.quietIcon)
                    .help("Build conventional commit message")
                    if !model.uiState.commitTemplates.isEmpty {
                        QuietOverflowMenu(
                            title: "Templates",
                            systemImage: "doc.plaintext",
                            help: "Fill the message from a commit template (Settings > Repositories)"
                        ) {
                            ForEach(model.uiState.commitTemplates) { template in
                                Button(template.name) {
                                    model.commitMessage = template.apply(
                                        branch: model.currentBranch?.name ?? "",
                                        files: model.staged.map(\.path)
                                    )
                                }
                            }
                        }
                    }
                    RecentMessagesMenu(model: model) { message in
                        if !CommitEditorLocator.replaceText(in: editor.view?.window, with: message) {
                            model.commitMessage = message
                        }
                    }
                }
            }
            .gridProbe("commitHeader", area: "commitBox")

            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.commitMessage)
                    .font(.scaled(.body, design: .monospaced))
                    .frame(minHeight: Layout.commitEditorMinHeight, maxHeight: Layout.commitEditorMaxHeight)
                    .scrollContentBackground(.hidden)
                    .padding(Space.xs)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .strokeBorder(overGuide ? SemanticColor.warning : Surface.hairline, lineWidth: 1)
                    )
                    .background(CommitEditorLocator(anchor: editor))
                    .focused(focus, equals: .commitMessage)
                    .accessibilityLabel("Commit message")
                    .onChange(of: model.commitMessage) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            model.commitValidationError = nil
                        }
                    }
                    .onKeyPress(keys: [Shortcut.commit.key]) { press in
                        if press.modifiers.contains(Shortcut.commit.modifiers) {
                            Task { await model.requestCommit() }
                            return .handled
                        }
                        return .ignored
                    }

                if model.commitMessage.isEmpty {
                    Text("Describe your changes")
                        .font(.scaled(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .gridProbe("commitEditor", area: "commitBox")

            if let validationError = model.commitValidationError {
                Text(validationError)
                    .font(.scaled(.caption))
                    .foregroundStyle(SemanticColor.error)
                    .gridProbe("commitError", area: "commitBox")
            }

            if let author {
                Label(author.text, systemImage: author.isWarning ? "exclamationmark.triangle" : "person.crop.circle")
                    .font(.scaled(.caption))
                    .foregroundStyle(author.isWarning ? SemanticColor.warning : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(author.help)
                    .accessibilityHint(author.help)
                    .gridProbe("commitAuthor", area: "commitBox")
            }

            if let summary = CommitCommand.optionsSummary(
                signOff: model.uiState.signsOffCommits,
                noVerify: model.uiState.skipsCommitHooks,
                resetAuthor: model.amendOptions.resetAuthor
            ) {
                Label(summary, systemImage: model.uiState.skipsCommitHooks ? "exclamationmark.triangle" : "info.circle")
                    .font(.scaled(.caption))
                    .foregroundStyle(model.uiState.skipsCommitHooks ? SemanticColor.warning : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("Change this in Options")
                    .gridProbe("commitOptions", area: "commitBox")
            }

            HStack(spacing: Space.sm) {
                Toggle("Amend", isOn: Binding(
                    get: { model.useAmend },
                    set: { enabled in Task { await model.setAmend(enabled) } }
                ))
                .toggleStyle(.checkbox)
                .help("Replace the last commit. Staged shows everything it will contain.")

                Menu {
                    Toggle("Sign Off", isOn: Binding(
                        get: { model.uiState.signsOffCommits },
                        set: { model.setCommitOption(\.signsOffCommits, $0) }
                    ))
                    Toggle("Skip Hooks", isOn: Binding(
                        get: { model.uiState.skipsCommitHooks },
                        set: { model.setCommitOption(\.skipsCommitHooks, $0) }
                    ))
                    if model.useAmend {
                        Toggle("Reset Author", isOn: $model.amendOptions.resetAuthor)
                    }
                } label: { ZoomedControlLabel(title: "Options") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sign off commits, skip hooks, or take over authorship when amending")

                if model.signingConfig.isEnabled {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.scaled(.caption2))
                        Text(model.signingConfig.format.displayName)
                            .font(.scaled(.caption2).weight(.medium))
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
                        .controlSize(Zoom.controlSize(.small))
                }

                Button("Commit") {
                    Task { await model.requestCommit() }
                }
                .zoomedButtonStyle(.glassProminent)
                .disabled(model.isCommitting)
                .keyboardShortcut(.commit)
                .help("Commit staged changes (\(Shortcut.commit.keys))")
            }
            .gridProbe("commitActions", area: "commitBox")
        }
        .padding(Space.md)
        .background(.bar)
        .gridArea("commitBox", inset: Space.md)
        .task(id: HostingAccountsModel.shared.revision) { await model.loadCommitIdentity() }
    }

    /// Who the next commit is from, and where that is set.
    private var author: (text: String, help: String, isWarning: Bool)? {
        if model.useAmend, !model.amendOptions.resetAuthor {
            guard let commit = model.headSHA.flatMap({ model.commitIndexByID[$0] }).map({ model.commits[$0] }) else { return nil }
            return ("\(commit.author) <\(commit.email)>", "Amend keeps the author of the commit. Turn on Reset Author in Options to change it.", false)
        }
        // These keep the author of the commit they apply.
        if let operation = model.inProgressState?.operation, operation != .merge, operation != .revert { return nil }
        guard let identity = model.commitIdentity else { return nil }
        guard !identity.name.value.isEmpty, !identity.email.value.isEmpty else {
            return ("No name and email for commits", "Set them in Settings > Git, or in this repository’s settings.", true)
        }
        let text = "\(identity.name.value) <\(identity.email.value)>"
        if identity.isAmbiguous {
            return (text, "Several accounts match, so their name and email are not used. Choose an account in this repository’s settings.", true)
        }
        let name = Self.title(of: identity.name.source), email = Self.title(of: identity.email.source)
        return (text, name == email ? "Name and email from \(name)" : "Name from \(name), email from \(email)", false)
    }

    private static func title(of source: CommitIdentity.Source) -> String {
        switch source {
        case .repository: "this repository’s git settings"
        case .account(let account): "the account \(account.label)"
        case .git: "git’s global settings"
        case .missing: "nowhere"
        }
    }
}

private struct RecentMessagesMenu: View {
    let model: RepoModel
    let use: (String) -> Void

    var body: some View {
        let messages = model.uiState.recentCommitMessages
        QuietOverflowMenu(
            title: "Recent commit messages",
            systemImage: "clock.arrow.circlepath",
            help: messages.isEmpty ? "Messages you commit with are listed here" : "Reuse one of the last messages"
        ) {
            ForEach(messages, id: \.self) { message in
                Button(Self.title(of: message)) { use(message) }
                    .help(message)
            }
            Divider()
            Button("Clear Recent Messages…") { model.showConfirmClearMessages = true }
        }
        .disabled(messages.isEmpty)
    }

    private static func title(of message: String) -> String {
        let line = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > 64 ? line.prefix(64) + "…" : line
    }
}

/// Reaches the text view of the commit message, because text set through SwiftUI cannot be undone.
struct CommitEditorLocator: NSViewRepresentable {
    final class Anchor { weak var view: NSView? }
    let anchor: Anchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }

    /// Replaces the whole message like a paste would, so ⌘Z brings the old one back. False when there is no editor.
    @MainActor static func replaceText(in window: NSWindow?, with text: String) -> Bool {
        guard let window, let editor = textView(in: window.contentView) else { return false }
        window.makeFirstResponder(editor)
        editor.breakUndoCoalescing()
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.breakUndoCoalescing()
        return true
    }

    /// The commit box has the only editable text view of the window; text fields use a field editor.
    @MainActor static func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? NSTextView, text.isEditable, !text.isFieldEditor { return text }
        for child in view.subviews {
            if let found = textView(in: child) { return found }
        }
        return nil
    }
}
