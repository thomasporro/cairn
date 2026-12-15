import GitCore
import SwiftUI

struct ConventionalCommitSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    private let types = ConventionalCommitType.defaultTypes

    @State private var selectedType: String = "feat"
    @State private var scope: String = ""
    @State private var descriptionText: String = ""
    @State private var detail: String = ""
    @State private var breakingChanges: String = ""
    @State private var closedIssue: String = ""

    private var currentType: ConventionalCommitType? {
        types.first { $0.type == selectedType }
    }

    private var trimmedDescription: String {
        descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var preview: String {
        ConventionalCommitMessage(
            type: selectedType,
            scope: scope,
            description: trimmedDescription.isEmpty ? "<short description>" : trimmedDescription,
            detail: detail,
            breakingChanges: breakingChanges,
            closedIssue: closedIssue
        ).format()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Conventional Commit")
                .font(.headline)
                .gridProbe("convTitle", area: "conventionalCommitSheet")

            Form {
                Picker("Type", selection: $selectedType) {
                    ForEach(types) { item in
                        Text("\(item.type) — \(item.name)").tag(item.type)
                    }
                }
                if let desc = currentType?.description {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                TextField("Scope", text: $scope, prompt: Text("Optional (e.g. ui, parser)"))
                TextField("Description", text: $descriptionText, prompt: Text("Short summary of the change"))
                TextField("Detail", text: $detail, prompt: Text("Optional body"), axis: .vertical)
                    .lineLimit(2...4)
                TextField("Breaking Changes", text: $breakingChanges, prompt: Text("Optional (adds ! and BREAKING CHANGE:)"))
                TextField("Closed Issue", text: $closedIssue, prompt: Text("Optional (e.g. #42)"))
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("convForm", area: "conventionalCommitSheet")

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(preview)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(trimmedDescription.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.sm)
                    .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).stroke(Surface.hairline, lineWidth: 1))
            }
            .gridProbe("convPreview", area: "conventionalCommitSheet")

            HStack {
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.commitMessage = ConventionalCommitMessage(
                        type: selectedType,
                        scope: scope,
                        description: descriptionText,
                        detail: detail,
                        breakingChanges: breakingChanges,
                        closedIssue: closedIssue
                    ).format()
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedDescription.isEmpty)
            }
            .gridProbe("convActions", area: "conventionalCommitSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .gridArea("conventionalCommitSheet", inset: Space.margin)
    }
}
