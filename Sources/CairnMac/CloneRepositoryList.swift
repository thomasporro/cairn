import AppKit
import GitCore
import SwiftUI

/// The repositories of an account in the Clone sheet, filtered as the user types.
struct CloneRepositoryList: View {
    let account: HostingAccount
    @Binding var selection: HostedRepository?
    /// Answers for self-checks, which must not reach a host.
    static var testSend: AccountConnectionTest.Send?
    static var testFilter = ""

    @Environment(LauncherModel.self) private var launcher
    private let accounts = HostingAccountsModel.shared
    @State private var repositories: [HostedRepository] = []
    @State private var loadedAccount: UUID?
    @State private var isLoading = true
    @State private var failure: (any Error)?
    @State private var filter = CloneRepositoryList.testFilter
    @State private var attempt = 0
    @FocusState private var isFilterFocused: Bool

    private struct LoadKey: Equatable {
        let account: HostingAccount
        let revision: Int
        let attempt: Int
    }

    /// Groups in the order they arrive: GitHub sends the last changed repositories first.
    private var groups: [(name: String, items: [HostedRepository])] {
        var order: [String] = [], items: [String: [HostedRepository]] = [:]
        for repository in repositories where repository.matches(filter) {
            if items[repository.group] == nil { order.append(repository.group) }
            items[repository.group, default: []].append(repository)
        }
        return order.map { ($0, items[$0] ?? []) }
    }

    var body: some View {
        let groups = groups
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                PaneFieldWell {
                    TextField("Filter Repositories", text: $filter, prompt: Text("Filter Repositories"))
                        .focused($isFilterFocused)
                        .onKeyPress(.downArrow) { move(1, in: groups) }
                        .onKeyPress(.upArrow) { move(-1, in: groups) }
                    if isLoading { ProgressView().controlSize(.mini) }
                }
                Button { attempt += 1 } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .labelStyle(.titleAndIcon)
                    .disabled(isLoading)
                    .help("Load the list again")
                    .accessibilityLabel("Reload Repositories")
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.name) { group in
                            Text(group.name)
                                .font(.scaled(.caption).weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, Space.xs)
                            ForEach(group.items) { row($0).id($0.id) }
                        }
                    }
                    .padding(Space.xs)
                }
                .overlay { if groups.isEmpty { emptyState } }
                .frame(height: Layout.cloneListHeight)
                .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Surface.hairline))
                .onChange(of: selection) { if let selection { proxy.scrollTo(selection.id) } }
            }

            if let failure, !repositories.isEmpty { errorRow(failure) }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .onChange(of: filter) {
            // Never clone what the user cannot see.
            if let selection, !selection.matches(filter) { self.selection = nil }
        }
        .task(id: LoadKey(account: account, revision: accounts.revision, attempt: attempt)) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reloadAfterReturn() }
        .onAppear { isFilterFocused = true }
    }

    private func row(_ repository: HostedRepository) -> some View {
        let isSelected = repository == selection
        return HStack(spacing: Space.xs) {
            Text(repository.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if repository.isPrivate {
                Label("Private", systemImage: "lock.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.scaled(.caption2))
                    .foregroundStyle(isSelected ? Palette.onAccent : .secondary)
                    .padding(.horizontal, Space.xs)
                    .overlay(Capsule().strokeBorder(isSelected ? Palette.onAccent : Surface.hairline))
            }
        }
            .font(.scaled(.callout))
            .foregroundStyle(isSelected ? Palette.onAccent : .primary)
            .padding(.horizontal, Space.sm)
            .frame(maxWidth: .infinity, minHeight: Layout.historyRowHeight, alignment: .leading)
            .background(isSelected ? Palette.accent : .clear, in: RoundedRectangle(cornerRadius: Radius.xs))
            .contentShape(Rectangle())
            .onTapGesture { selection = repository }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(repository.name), \(repository.group)\(repository.isPrivate ? ", private" : "")")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = repository }
    }

    @ViewBuilder private var emptyState: some View {
        if let failure {
            errorRow(failure).padding(Space.md)
        } else if isLoading {
            Text("Loading repositories…").font(.scaled(.callout)).foregroundStyle(.secondary)
        } else {
            Text(repositories.isEmpty ? "This account has no repositories Cairn can see." : "No repository matches “\(filter)”.")
                .font(.scaled(.callout))
                .foregroundStyle(.secondary)
        }
    }

    private func errorRow(_ error: any Error) -> some View {
        let message = switch error {
        // The user cancelled the question about the Keychain.
        case is CancellationError: "Cairn needs the access token to list the repositories."
        case is URLError: error.localizedDescription
        default: "\(error)"
        }
        return SheetBanner(kind: .error, message: message) {
            if let fix = AccountFix(error) {
                Button(fix.title) { launcher.editAccount(fix.editor) }.controlSize(.small)
            } else if account.provider == .azureDevOps, account.organization.isEmpty {
                Button("Edit Account…") { launcher.editAccount(AccountEditor(existing: account)) }.controlSize(.small)
            } else {
                Button("Try Again") { attempt += 1 }.controlSize(.small)
            }
        }
    }

    private func move(_ step: Int, in groups: [(name: String, items: [HostedRepository])]) -> KeyPress.Result {
        let shown = groups.flatMap(\.items)
        guard !shown.isEmpty else { return .ignored }
        let index = selection.flatMap { shown.firstIndex(of: $0) }.map { $0 + step } ?? 0
        selection = shown[min(max(index, 0), shown.count - 1)]
        return .handled
    }

    private func load() async {
        // The same account again: its rows stay until the new answer is complete.
        let isReload = loadedAccount == account.id && !repositories.isEmpty
        if !isReload { (repositories, selection) = ([], nil) }
        (loadedAccount, failure, isLoading) = (account.id, nil, true)
        var loaded: [HostedRepository] = []
        do {
            guard let signIn = AccountSignIn.current else { return }
            let offline: AccountConnectionTest.Send = { _ in throw URLError(.notConnectedToInternet) }
            let send = Self.testSend ?? (TestRun.isActive ? offline : AccountConnectionTest.send)
            try await AccountRepositories.load(for: account, token: signIn.token(of: account), send: send) { page in
                guard !Task.isCancelled else { return }
                // A repository that changes while the pages load can come twice.
                let known = Set(loaded.map(\.id))
                loaded += page.filter { !known.contains($0.id) }
                if !isReload { repositories = loaded }
            }
            guard !Task.isCancelled else { return }
            repositories = loaded
            if let selection, !loaded.contains(selection) { self.selection = nil }
        } catch {
            // Another account or a closed sheet: the next load owns the list.
            guard !Task.isCancelled else { return }
            if (error as? AccountSignInError)?.reason == .rejected { (repositories, selection) = ([], nil) }
            failure = error
        }
        isLoading = false
    }

    /// The user may come back from the host's page, where the token now reaches other repositories.
    private func reloadAfterReturn() {
        // Not after a question about the Keychain, which also takes the user away and would come again.
        if failure is CancellationError || (failure as? AccountSignInError)?.reason == .locked { return }
        if !isLoading { attempt += 1 }
    }
}
