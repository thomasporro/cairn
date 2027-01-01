import GitCore
import SwiftUI

/// A pull request that is not created yet. `PullRequestDraft` in GitCore decides what it would have.
@MainActor @Observable
final class NewPullRequestModel {
    enum Step { case push, create }

    let route: PullRequestRoute
    let branch: Branch
    private(set) var targets: [String]?
    var target = ""
    /// nil for the first one, "" for none.
    var template: String?
    var text = PullRequestText(title: "", body: "")
    /// What Cairn wrote. A field that still has it follows another target or template.
    private var written = PullRequestText(title: "", body: "")
    var isDraft = false
    var reviewers: Set<String> = []
    var assignees: Set<String> = []
    var labels: Set<String> = []

    private(set) var draft: PullRequestDraft?
    private(set) var hasAccount: Bool?
    private(set) var existing: PullRequest?
    /// nil until the host has answered.
    private(set) var choices: PullRequestChoices?
    private(set) var step: Step?
    private(set) var output = ""
    /// Why git could not compare the branches.
    private(set) var problem: String?
    private(set) var failure: (any Error)?
    private var isCreated = false
    /// The list that is open, by its title.
    var openList: String?

    init(route: PullRequestRoute, branch: Branch) { (self.route, self.branch) = (route, branch) }

    struct Key: Hashable {
        let target: String, template: String?, accounts: Int
    }
    var key: Key { Key(target: target, template: template, accounts: HostingAccountsModel.shared.revision) }

    /// Another template would throw away what the user wrote.
    var canChooseTemplate: Bool { text.body == written.body || text.body.allSatisfy(\.isWhitespace) }

    var canCreate: Bool {
        guard step == nil, hasAccount == true, existing == nil, text.isValid, let draft, !draft.commits.isEmpty else { return false }
        if case .diverged = draft.push { return false }
        return true
    }

    // MARK: Load

    /// Runs when the sheet opens, and again for another target, template or account.
    func load(_ model: RepoModel) async {
        guard let url = model.url, step == nil else { return }
        if targets == nil {
            let found = await route.targets(in: model.branches, repo: url)
            guard !Task.isCancelled else { return }
            let saved = model.uiState.pullRequestDraft(of: route)
            targets = found
            if let saved { text = saved.text }
            // The change of the target starts this again.
            if let first = saved.flatMap({ found.contains($0.target) ? $0.target : nil }) ?? found.first { return target = first }
        }
        guard !target.isEmpty else { return }
        await loadDraft(url)
        guard !Task.isCancelled else { return }
        await ask(url)
    }

    private func loadDraft(_ url: URL) async {
        do {
            let next = try await PullRequestDraft.load(route, target: target, template: template, in: url)
            guard !Task.isCancelled else { return }
            if canChooseTemplate, template != nil { text.body = written.body }
            text = text.moved(from: written, to: next.text)
            (draft, written, problem) = (next, next.text, nil)
        } catch {
            guard !Task.isCancelled else { return }
            (draft, problem) = (nil, "\(error)")
        }
    }

    /// The host: is there one already, and who can review it.
    private func ask(_ url: URL) async {
        guard let send = RepoModel.pullRequestSend else { return }
        existing = nil
        do {
            let provider = try await PullRequests.provider(for: route, in: url, send: send)
            guard !Task.isCancelled else { return }
            hasAccount = provider.hasAccount
            guard provider.hasAccount else { return }
            let found = draft?.push == .newBranch ? nil : try await provider.forBranch(route.branch, into: target)
            guard !Task.isCancelled else { return }
            (existing, failure) = (found, nil)
            // It works without them too.
            if choices == nil { choices = (try? await provider.choices()) ?? (Task.isCancelled ? nil : PullRequestChoices()) }
        } catch {
            guard !Task.isCancelled else { return }
            failure = error
        }
    }

    // MARK: Create

    func create(_ model: RepoModel) async {
        guard canCreate, let url = model.url, let send = RepoModel.pullRequestSend, let draft else { return }
        failure = nil
        defer { step = nil }
        do {
            // Asks for the account before anything is pushed.
            let provider = try await PullRequests.provider(for: route, in: url, send: send)
            if draft.push != .none, let local = route.local {
                (step, output) = (.push, "")
                _ = try await model.withWatcherSuspended {
                    try await PushCommand.push(localBranch: local, remote: route.remote, remoteBranch: route.branch, setUpstream: route.setsUpstream, in: url) { line in
                        Task { @MainActor in self.output = line }
                    }
                }
                await model.reload()
                model.pullRequestsChanged()
                await loadDraft(url)
                try Task.checkCancellation()
            }
            step = .create
            if let found = try await provider.forBranch(route.branch, into: target) { return existing = found }
            let item: PullRequest
            do {
                item = try await provider.create(NewPullRequest(title: text.title, body: text.body, source: route.branch, target: target, isDraft: isDraft))
            } catch PullRequestError.unconfirmed {
                existing = try? await provider.forBranch(route.branch, into: target)
                if existing == nil { throw PullRequestError.unconfirmed }
                return
            }
            await finish(item, provider, model)
        } catch {
            if !(error is CancellationError) { failure = error }
        }
    }

    /// It is there now, so nothing that goes wrong from here on keeps the sheet open.
    private func finish(_ item: PullRequest, _ provider: any PullRequestProvider, _ model: RepoModel) async {
        var item = item, missing: String?
        if !(reviewers.isEmpty && assignees.isEmpty && labels.isEmpty) {
            func list(_ set: Set<String>) -> [String]? { set.isEmpty ? nil : set.sorted() }
            do {
                item = try await provider.update(item, PullRequestChange(reviewers: list(reviewers), assignees: list(assignees), labels: list(labels)))
            } catch { missing = "\(error)" }
        }
        isCreated = true
        model.uiState.setPullRequestDraft(nil, target: target, of: route)
        model.persistUIState()
        model.pullRequestsChanged()
        model.activeSheet = nil
        model.openPullRequest(PullRequestPageModel(number: item.number, context: route.context, listed: item))
        model.showToast(AppToast(
            kind: missing == nil ? .info : .warning, title: "Created Pull Request \(item.reference)",
            message: missing.map { "Not all reviewers, assignees and labels were set. \($0)" } ?? item.title, action: .copyLink(item.webURL)
        ))
    }

    /// Keeps what the user wrote, so that closing the sheet loses nothing.
    func keep(_ model: RepoModel) {
        guard draft != nil, !isCreated else { return }
        let isChanged = text != written || target != targets?.first
        model.uiState.setPullRequestDraft(isChanged ? text : nil, target: target, of: route)
        model.persistUIState()
    }
}

struct CreatePullRequestSheet: View {
    @Bindable var new: NewPullRequestModel
    let model: RepoModel
    let onDismiss: () -> Void
    @Environment(LauncherModel.self) private var launcher
    @State private var task: Task<Void, Never>?

    private var route: PullRequestRoute { new.route }

    var body: some View {
        SheetShell(
            title: "Create Pull Request", subtitle: "\(route.context.organization ?? "")/\(route.context.repository ?? "")", symbol: "arrow.triangle.pull",
            width: Layout.wideSheetWidth, gridArea: "createPullRequestSheet", onCancel: cancel
        ) {
            if new.hasAccount == false { noAccount } else { form }
        } footer: {
            if new.step != nil { ProgressView().controlSize(Zoom.controlSize(.small)).accessibilityLabel(new.step == .push ? "Pushing" : "Creating") }
            Spacer()
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
                .disabled(new.step == .create)
            if new.hasAccount != false {
                Button(new.draft.map { $0.push != .none } == true ? "Push and Create" : "Create") { task = Task { await new.create(model) } }
                    .zoomedButtonStyle(.glassProminent)
                    .sheetKey(.confirmSheet)
                    .disabled(!new.canCreate)
            }
        }
        .task(id: new.key) { await new.load(model) }
        .task(id: new.text) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { new.keep(model) }
        }
        .onDisappear {
            task?.cancel()
            new.keep(model)
        }
    }

    /// A push can be stopped, a request that is on its way cannot.
    private func cancel() {
        switch new.step {
        case .push: task?.cancel()
        case .create: break
        case nil: onDismiss()
        }
    }

    // MARK: Form

    @ViewBuilder private var form: some View {
        Group {
            SheetSection {
                SheetRow("Source") {
                    Text("\(route.remote)/\(route.branch)").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled)
                }
                SheetRowDivider()
                SheetRow("Target", caption: route.isFork ? "In the repository you forked" : nil) {
                    Picker("Target", selection: $new.target) {
                        ForEach(new.targets ?? [], id: \.self) { Text($0).tag($0) }
                    }
                    .sheetPopup()
                    .disabled(new.targets?.isEmpty != false)
                }
                if let draft = new.draft, draft.templates.count > 1 || draft.template != draft.templates.first {
                    SheetRowDivider()
                    SheetRow("Template") {
                        Picker("Template", selection: Binding { draft.template ?? "" } set: { new.template = $0 }) {
                            ForEach(draft.templates, id: \.self) { Text((($0 as NSString).lastPathComponent as NSString).deletingPathExtension).tag($0) }
                            Divider()
                            Text("None").tag("")
                        }
                        .sheetPopup()
                        .disabled(!new.canChooseTemplate)
                        .help(new.canChooseTemplate ? "" : "Empty the description to choose another template")
                    }
                }
            }
            TextField("Title", text: $new.text.title)
                .textFieldStyle(.roundedBorder)
            MarkdownEditor(
                text: $new.text.body, prompt: "Describe the change", context: route.context, rules: model.issueTrackerRules, minHeight: Layout.commitDiffMinHeight / 2
            )
            SheetSection {
                if let choices = new.choices, choices != PullRequestChoices() {
                    ChoiceRow(title: "Reviewers", items: choices.reviewers.map { .init(id: $0.login, name: $0.shownName) }, chosen: $new.reviewers, open: $new.openList)
                    SheetRowDivider()
                    if route.context.provider.hasAssignees {
                        ChoiceRow(title: "Assignees", items: choices.assignees.map { .init(id: $0.login, name: $0.shownName) }, chosen: $new.assignees, open: $new.openList)
                        SheetRowDivider()
                    }
                    ChoiceRow(title: "Labels", items: choices.labels.map { .init(id: $0.name, name: $0.name, color: $0.color) }, chosen: $new.labels, open: $new.openList)
                    SheetRowDivider()
                }
                SheetToggleRow("Create as Draft", subtitle: "Nobody is asked for a review yet.", isOn: $new.isDraft)
            }
        }
        .disabled(new.step != nil)
        if let draft = new.draft, !draft.commits.isEmpty { summary(draft) }
        banners
    }

    private func summary(_ draft: PullRequestDraft) -> some View {
        func count(_ count: Int, _ one: String) -> String { "\(count.formatted()) \(one)\(count == 1 ? "" : "s")" }
        return Text("\(count(draft.commits.count, "commit")), \(count(draft.fileCount, "file")) changed, +\(draft.stat.added.formatted()) −\(draft.stat.deleted.formatted())")
            .font(.scaled(.callout))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var banners: some View {
        if new.targets?.isEmpty == true {
            SheetBanner(kind: .warning, message: "Cairn doesn’t know the branches of \(route.base) yet. Fetch it first.") {
                Button("Fetch…") { model.activeSheet = .fetch }
            }
        }
        if let problem = new.problem { SheetBanner(kind: .error, message: problem) }
        if let existing = new.existing {
            SheetBanner(kind: .info, message: "Pull request \(existing.reference) already exists for this branch and target.") {
                Button("Open") {
                    onDismiss()
                    model.openPullRequest(PullRequestPageModel(number: existing.number, context: route.context, listed: existing))
                }
            }
        } else if let draft = new.draft {
            if draft.commits.isEmpty {
                SheetBanner(kind: .warning, message: "\(new.target) already contains every commit of \(route.branch).")
            } else if new.step == .push {
                SheetProgressStrip(text: new.output.isEmpty ? "Pushing…" : new.output)
            } else { pushBanner(draft) }
        }
        if let failure = new.failure {
            if failure is AccountSignInError {
                RemoteErrorBanner(error: failure) { Task { await new.load(model) } }
            } else {
                SheetBanner(kind: .error, message: "\(failure)") {
                    if new.hasAccount == nil { Button("Retry") { Task { await new.load(model) } } }
                }
            }
        }
    }

    @ViewBuilder private func pushBanner(_ draft: PullRequestDraft, always: Bool = false) -> some View {
        if let text = draft.push.text(route) {
            var isDiverged: Bool { if case .diverged = draft.push { true } else { false } }
            SheetBanner(kind: isDiverged ? .warning : .info, message: text) {
                // Else the main button does it.
                if isDiverged || always { Button("Push…") { model.activeSheet = .pushBranch(new.branch) } }
            }
        }
    }

    // MARK: No account

    @ViewBuilder private var noAccount: some View {
        let isPushed = new.draft?.push != .newBranch
        SheetBanner(kind: .info, message: "Connect your \(HostingAccount.displayName(for: route.context.provider)) account to create pull requests in Cairn.") {
            Button("Connect Account…") {
                launcher.editAccount(AccountEditor(existing: nil, draft: route.context.newAccount))
            }
            Button("Create in Browser") {
                onDismiss()
                model.createPullRequestInBrowser(from: new.branch)
            }
            .disabled(!isPushed)
        }
        if let draft = new.draft { pushBanner(draft, always: true) }
    }
}

/// Some of many, chosen in a list with a search field.
private struct ChoiceRow: View {
    struct Item: Identifiable {
        let id: String
        let name: String
        var color: String?
    }

    let title: String
    let items: [Item]
    @Binding var chosen: Set<String>
    @Binding var open: String?

    private var names: String {
        let names = items.filter { chosen.contains($0.id) }.map(\.name).sorted()
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    var body: some View {
        SheetRow(title) {
            Button { open = title } label: {
                Text(names).lineLimit(1).truncationMode(.tail)
            }
            .controlSize(.small)
            .disabled(items.isEmpty)
            .accessibilityLabel("\(title): \(names)")
            .popover(isPresented: Binding { open == title } set: { if !$0 { open = nil } }, arrowEdge: .bottom) { ChoiceList(title: title, items: items, chosen: $chosen) }
            .frame(maxWidth: Layout.sheetFieldWidth, alignment: .trailing)
        }
    }
}

/// The arrow keys move in the list while the search field has the focus, and Return chooses.
private struct ChoiceList: View {
    let title: String
    let items: [ChoiceRow.Item]
    @Binding var chosen: Set<String>
    @State private var filter = ""
    @State private var current: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        let shown = PaletteFilter.ranked(items, filter: filter) { [$0.name] }
        let marked = shown.contains { $0.id == current } ? current : shown.first?.id
        VStack(alignment: .leading, spacing: Space.sm) {
            TextField("Search \(title)", text: $filter)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { if let marked { toggle(marked) } }
                .onKeyPress(.downArrow) { move(1, from: marked, in: shown) }
                .onKeyPress(.upArrow) { move(-1, from: marked, in: shown) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { item in row(item, isMarked: item.id == marked) }
                    }
                }
                .onChange(of: current) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .frame(height: min(Layout.commitDiffMinHeight, CGFloat(max(items.count, 3)) * Space.xxl))
            .overlay { if shown.isEmpty { Text("No Results").foregroundStyle(.secondary) } }
        }
        .padding(Space.md)
        .frame(width: Layout.sheetFieldWidth)
        .onAppear { isFocused = true }
    }

    private func row(_ item: ChoiceRow.Item, isMarked: Bool) -> some View {
        let isChosen = chosen.contains(item.id)
        return Button { toggle(item.id) } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: "checkmark").opacity(isChosen ? 1 : 0)
                if let color = item.color {
                    Circle().fill(UInt32(color, radix: 16).map { Color(light: $0, dark: $0) } ?? .secondary).frame(width: Space.sm, height: Space.sm)
                }
                Text(item.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.sm)
            .frame(minHeight: Space.xxl)
            .background(isMarked ? Surface.countFill : .clear, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func toggle(_ id: String) {
        current = id
        if chosen.remove(id) == nil { chosen.insert(id) }
    }

    private func move(_ step: Int, from id: String?, in shown: [ChoiceRow.Item]) -> KeyPress.Result {
        guard let index = shown.firstIndex(where: { $0.id == id }) else { return .ignored }
        current = shown[min(max(index + step, 0), shown.count - 1)].id
        return .handled
    }
}
