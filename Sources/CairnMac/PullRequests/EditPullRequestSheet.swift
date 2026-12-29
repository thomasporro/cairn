import GitCore
import SwiftUI

struct EditPullRequestSheet: View {
    let page: PullRequestPageModel
    let model: RepoModel
    let onDismiss: () -> Void
    /// What the fields started from, or the newer text the user chose to replace.
    @State private var opened: PullRequestText
    @State private var text: PullRequestText
    /// What someone else saved meanwhile.
    @State private var theirs: PullRequestText?
    @State private var errorMessage: String?

    init(page: PullRequestPageModel, pullRequest: PullRequest, model: RepoModel, onDismiss: @escaping () -> Void) {
        self.page = page
        self.model = model
        self.onDismiss = onDismiss
        let text = PullRequestText(pullRequest)
        _opened = State(initialValue: text)
        _text = State(initialValue: text)
    }

    var body: some View {
        SheetShell(
            title: "Edit Title and Description", subtitle: "Pull request #\(page.number)", symbol: "pencil", width: Layout.wideSheetWidth,
            gridArea: "editPullRequestSheet", onCancel: onDismiss
        ) {
            TextField("Title", text: $text.title)
                .textFieldStyle(.roundedBorder)
                .disabled(page.isSending)
            MarkdownEditor(
                text: $text.body, prompt: "Describe the change", context: page.context, rules: model.issueTrackerRules, minHeight: Layout.commitDiffMinHeight / 2
            )
            .disabled(page.isSending)
            if let theirs {
                SheetBanner(kind: .warning, message: "Someone else changed this pull request meanwhile. Which version do you want to keep?") {
                    Button("Use Theirs") {
                        (text, opened, self.theirs) = (text.yielding(to: theirs, opened: opened), theirs, nil)
                    }
                    Button("Keep Mine") {
                        // Theirs is what gets replaced now, and the user has seen it.
                        (text, opened, self.theirs) = (text.moved(from: opened, to: theirs), theirs, nil)
                        save()
                    }
                }
                SheetSection("Their Version") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            Text(theirs.title).fontWeight(.semibold)
                            Text(theirs.body)
                        }
                        .font(.scaled(.callout))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.md)
                    }
                    .frame(maxHeight: Layout.commitFilesMinHeight)
                }
            }
            if let errorMessage { SheetBanner(kind: .error, message: errorMessage) }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
            Button("Save", action: save)
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(page.isSending || !text.isValid || text == opened || theirs != nil)
        }
    }

    private func save() {
        errorMessage = nil
        Task {
            let result = await page.save(text, opened: opened, model)
            if result.isSaved { return onDismiss() }
            theirs = result.theirs
            // The sheet covers the page.
            errorMessage = page.failure
            page.failure = nil
        }
    }
}
