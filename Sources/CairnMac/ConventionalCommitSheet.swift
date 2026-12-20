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
        SheetShell(
            title: "Conventional Commit",
            subtitle: "Compose a structured commit message",
            symbol: "text.badge.checkmark",
            gridArea: "conventionalCommitSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Message") {
                SheetRow("Type", caption: currentType?.description) {
                    Picker("Type", selection: $selectedType) {
                        ForEach(types) { item in
                            Text("\(item.type) — \(item.name)").tag(item.type)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }

                SheetRowDivider()

                SheetRow("Scope") {
                    TextField("Scope", text: $scope, prompt: Text("Optional (e.g. ui, parser)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                }

                SheetRowDivider()

                SheetRow("Description") {
                    TextField("Description", text: $descriptionText, prompt: Text("Short summary of the change"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                }

                SheetRowDivider()

                SheetRow("Detail") {
                    TextField("Detail", text: $detail, prompt: Text("Optional body"), axis: .vertical)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...4)
                        .frame(width: Zoom.pt(248))
                }

                SheetRowDivider()

                SheetRow("Breaking Changes") {
                    TextField("Breaking Changes", text: $breakingChanges, prompt: Text("Optional (adds ! and footer)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                }

                SheetRowDivider()

                SheetRow("Closed Issue") {
                    TextField("Closed Issue", text: $closedIssue, prompt: Text("Optional (e.g. #42)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                }
            }

            SheetSection("Preview") {
                Text(preview)
                    .font(.scaled(.callout, design: .monospaced))
                    .foregroundStyle(trimmedDescription.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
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
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedDescription.isEmpty)
        }
    }
}
