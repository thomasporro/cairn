import GitCore
import SwiftUI

/// Settings > Git > Git Hosting Accounts: the accounts that sign in, with access tokens for Azure DevOps, GitHub, GitLab,
/// Bitbucket, Codeberg, Gitea/Forgejo, and Gitee (tokens stored in macOS Keychain).
struct AccountsSettings: View {
    @Bindable private var model = HostingAccountsModel.shared
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if let fileError = model.fileError {
                SheetBanner(kind: .error, message: "\(fileError) It was left as it is.") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.fileURL])
                    }
                    .controlSize(.small)
                }
            } else if model.accounts.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("No hosting accounts configured")
                        .font(.scaled(.callout).weight(.medium))
                    Text("Add a Personal Access Token for Azure DevOps, GitHub, GitLab, or other Git hosts to fetch, pull and push without a password, and to load avatars. Tokens are kept in the macOS Keychain.")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Space.xs)
            } else {
                ForEach(model.accounts) { account in
                    HStack(spacing: Space.sm) {
                        RemoteProviderIcon(provider: account.provider, size: Layout.refBadgeIconSize)
                            .foregroundStyle(.white)
                            .frame(width: Layout.settingsIconBadgeSize, height: Layout.settingsIconBadgeSize)
                            .background(
                                Self.badgeColor(for: account.provider).gradient,
                                in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.displayTitle)
                                .font(.scaled(.callout).weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: Space.xs) {
                                Text(account.displaySubtitle)
                                    .foregroundStyle(.secondary)
                                if let expiry = account.expiryText() {
                                    Text("·").foregroundStyle(.secondary)
                                    Text(expiry)
                                        .foregroundStyle(account.expiresSoon() ? AnyShapeStyle(SemanticColor.warning) : AnyShapeStyle(.secondary))
                                        .layoutPriority(1)
                                }
                            }
                            .font(.scaled(.caption))
                            .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        if model.tokenStatus[account.id] == .saved {
                            Image(systemName: "key.fill")
                                .font(.scaled(.caption))
                                .foregroundStyle(.secondary)
                                .help("Token stored in Keychain")
                        }

                        Button("Edit…") {
                            model.editor = AccountEditor(existing: account)
                        }
                        .controlSize(.small)

                        Button(role: .destructive) {
                            attempt { try model.delete(account) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .zoomedButtonStyle(.borderless)
                        .help("Remove account")
                        .accessibilityLabel("Remove \(account.displayTitle)")
                    }
                    .padding(.vertical, 2)
                }
            }

            if model.needsKeychainAccess {
                SheetBanner(
                    kind: .info,
                    message: "Cairn needs your permission to read the saved access tokens. macOS asks because Cairn was updated. Choose Always Allow."
                ) {
                    Button("Allow Access…") {
                        Task {
                            do {
                                try await model.allowKeychainAccess()
                                errorMessage = nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }

            HStack {
                Button("Add Account…") {
                    model.editor = AccountEditor(existing: nil)
                }
                .disabled(model.fileError != nil)
                .zoomedButtonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()
            }
            .settingsItem(.hostingAccounts)
            .onAppear { model.refresh() }
            .sheet(item: $model.editor) { editor in
                AccountEditorSheet(existing: editor.existing, draft: editor.draft) { provider, host, org, username, token, expires, commitName, commitEmail in
                    attempt {
                        if let account = editor.existing {
                            try model.update(
                                account,
                                provider: provider,
                                host: host,
                                organization: org,
                                username: username,
                                newToken: token.isEmpty ? nil : token,
                                expires: expires,
                                commitName: commitName,
                                commitEmail: commitEmail
                            )
                        } else {
                            try model.add(
                                provider: provider,
                                host: host,
                                organization: org,
                                username: username,
                                token: token,
                                expires: expires,
                                commitName: commitName,
                                commitEmail: commitEmail
                            )
                        }
                    }
                }
            }
        } header: {
            Text(SettingsItem.hostingAccounts.title)
                .zoomedSectionHeader()
        } footer: {
            Text("Cairn signs in with the account that matches a repository’s HTTPS remote. Without one, git’s saved credentials sign in. SSH remotes use your SSH key.")
                .zoomedSectionFooter()
        }

        if let errorMessage {
            Section {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                    .font(.scaled(.caption))
            }
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func badgeColor(for provider: GitHostingProvider) -> Color {
        switch provider {
        case .azureDevOps: .blue
        case .github: .gray
        case .gitlab: .orange
        case .bitbucket: .indigo
        case .codeberg: .teal
        case .gitea: .green
        case .gitee: .red
        case .sourcehut, .awsCodeCommit: .gray
        }
    }
}

struct AccountEditorSheet: View {
    let existing: HostingAccount?
    let onSave: (GitHostingProvider, String, String, String, String, String?, String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var provider: GitHostingProvider
    @State private var host: String
    @State private var organization: String
    @State private var username: String
    @State private var token: String = ""
    @State private var expires: String?
    @State private var commitName: String
    @State private var commitEmail: String
    @State private var isTesting = false
    @State private var testResult: Result<AccountConnectionTest.Report, Error>? = testReport.map { .success($0) }
    /// What the sheet opens with in a snapshot.
    static var testReport: AccountConnectionTest.Report?
    @State private var testTask: Task<Void, Never>?

    init(
        existing: HostingAccount?,
        draft: HostingAccount?,
        onSave: @escaping (GitHostingProvider, String, String, String, String, String?, String, String) -> Void
    ) {
        self.existing = existing
        self.onSave = onSave
        let initial = existing ?? draft
        let initialProvider = initial?.provider ?? .azureDevOps
        _provider = State(initialValue: initialProvider)
        _host = State(initialValue: initial?.host ?? HostingAccount.defaultHost(for: initialProvider))
        _organization = State(initialValue: initial?.organization ?? "")
        _username = State(initialValue: initial?.username ?? "")
        _expires = State(initialValue: existing?.expires)
        _commitName = State(initialValue: initial?.commitName ?? "")
        _commitEmail = State(initialValue: initial?.commitEmail ?? "")
    }

    private var canSave: Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return false }
        return keepsToken || !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The saved token is only used for the server it was saved for.
    private var keepsToken: Bool {
        existing?.keepsToken(provider: provider, host: host) == true
    }

    private var expiryCaption: String {
        let reminder = "Cairn reminds you 7 days before."
        guard HostingAccount.tellsExpiry(provider) else { return "Optional. " + reminder }
        return "\(HostingAccount.displayName(for: provider)) fills in the date. " + reminder
    }

    private var hasExpiryDate: Binding<Bool> {
        Binding(
            get: { expires != nil && expires != HostingAccount.neverExpires },
            set: { expires = $0 ? HostingAccount.day(of: Calendar.current.date(byAdding: .day, value: 90, to: .now) ?? .now) : nil }
        )
    }

    private var expiryDate: Binding<Date> {
        Binding(
            get: { HostingAccount(provider: provider, expires: expires).expiryDate ?? .now },
            set: { expires = HostingAccount.day(of: $0) }
        )
    }

    private var ownerTitle: String { provider == .azureDevOps ? "Organization" : "Owner" }

    private var tokenPage: URL? { HostingAccount.tokenPage(for: provider, host: host, organization: organization) }

    private var tokenPrompt: String {
        if keepsToken { return "Keep existing" }
        return existing == nil ? "Paste token" : "Token for this host"
    }

    var body: some View {
        SheetShell(
            title: existing == nil ? "Add Hosting Account" : "Edit Hosting Account",
            subtitle: "Signs in to fetch, pull and push, and loads avatars",
            symbol: "person.badge.key.fill",
            gridArea: "accountEditorSheet",
            onCancel: { dismiss() }
        ) {
            // Scrolls where the screen is too low for the whole sheet, so that Save stays in reach.
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    SheetSection("Account") {
                        SheetRow("Service") {
                            Picker("Service", selection: $provider) {
                                ForEach(HostingAccount.supportedProviders, id: \.self) { item in
                                    Text(HostingAccount.displayName(for: item)).tag(item)
                                }
                            }
                            .sheetPopup()
                            .onChange(of: provider) { oldValue, newValue in
                                if host.isEmpty || host == HostingAccount.defaultHost(for: oldValue) {
                                    host = HostingAccount.defaultHost(for: newValue)
                                }
                                testResult = nil
                            }
                        }

                        SheetRowDivider()

                        SheetRow("Host") {
                            TextField("Host", text: $host, prompt: Text(HostingAccount.defaultHost(for: provider)))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: Layout.sheetFieldWidth)
                                .onChange(of: host) { testResult = nil }
                        }

                        SheetRowDivider()

                        SheetRow(ownerTitle, caption: "Only for repositories of this owner. Empty for all.") {
                            TextField(ownerTitle, text: $organization, prompt: Text(provider == .azureDevOps ? "e.g. Contoso" : "Organization, group or user"))
                                .onChange(of: organization) { testResult = nil }
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: Layout.sheetFieldWidth)
                        }

                        SheetRowDivider()

                        SheetRow("Username") {
                            TextField("Username", text: $username, prompt: Text("Optional (email or username)"))
                                .onChange(of: username) { testResult = nil }
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: Layout.sheetFieldWidth)
                        }

                        SheetRowDivider()

                        SheetRow("Personal Access Token", caption: HostingAccount.tokenNote(for: provider)) {
                            SecureField(
                                "Personal Access Token",
                                text: $token,
                                prompt: Text(tokenPrompt)
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Layout.sheetFieldWidth)
                            .onChange(of: token) {
                                testResult = nil
                                // The saved date was of the token before.
                                if !token.isEmpty, expires == existing?.expires {
                                    expires = nil
                                } else if token.isEmpty, expires == nil {
                                    expires = existing?.expires
                                }
                            }
                        }

                        SheetRowDivider()

                        SheetRow("Expires", caption: expiryCaption) {
                            VStack(alignment: .trailing, spacing: Space.xs) {
                                HStack(spacing: Space.sm) {
                                    Toggle("On a date", isOn: hasExpiryDate)
                                    if hasExpiryDate.wrappedValue {
                                        DatePicker("Expires", selection: expiryDate, displayedComponents: .date)
                                            .labelsHidden()
                                            .datePickerStyle(.field)
                                    }
                                }
                                Toggle("Never expires", isOn: Binding(
                                    get: { expires == HostingAccount.neverExpires },
                                    set: { expires = $0 ? HostingAccount.neverExpires : nil }
                                ))
                            }
                            .toggleStyle(.checkbox)
                        }
                    }

                    SheetSection("Permissions to Enable") {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                            ForEach(HostingAccount.tokenPermissions(for: provider), id: \.self) { permission in
                                GridRow {
                                    Text(permission.name)
                                        .textSelection(.enabled)
                                    Text(permission.purpose)
                                        .foregroundStyle(.secondary)
                                    if let report { grantLabel(report.grants[permission.name]) }
                                }
                            }
                        }
                        .font(.scaled(.callout))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                    }

                    SheetSection("Commits") {
                        SheetRow("Commit Name", caption: "For repositories of this account. Empty for git’s own.") {
                            TextField("Commit Name", text: $commitName, prompt: Text("Optional"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: Layout.sheetFieldWidth)
                        }

                        SheetRowDivider()

                        SheetRow("Commit Email", caption: "Only in Cairn: commits made in the terminal don’t use it.") {
                            TextField("Commit Email", text: $commitEmail, prompt: Text("Optional"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: Layout.sheetFieldWidth)
                        }
                    }

                    if let testResult {
                        switch testResult {
                        case .success(let report):
                            SheetBanner(kind: report.grants.values.contains(.missing) ? .warning : .info, message: report.message)
                        case .failure(let error):
                            SheetBanner(kind: .warning, message: error.localizedDescription)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? Zoom.pt(800)) - Zoom.pt(200))
            .fixedSize(horizontal: false, vertical: true)
        } footer: {
            if let page = tokenPage {
                Button("Create Token…") { openURL(page) }
                    .buttonStyle(.secondaryGlass)
                    .help("Open the page for access tokens in your browser")
            } else if provider == .azureDevOps {
                Button("Create Token…") {}
                    .buttonStyle(.secondaryGlass)
                    .disabled(true)
                    .help("Enter the organization first")
            }

            Button("Test Connection") {
                runConnectionTest(savesWhenFine: false)
            }
            .buttonStyle(.secondaryGlass)
            .disabled(isTesting || (token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !keepsToken))

            if isTesting {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
            }

            Spacer()

            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)

            Button(saveTitle) {
                if saveStep == .check { runConnectionTest(savesWhenFine: true) } else { save() }
            }
            .zoomedButtonStyle(.glassProminent)
            .sheetKey(.confirmSheet)
            .disabled(!canSave || isTesting)
        }
        .onDisappear { testTask?.cancel() }
    }

    private var typedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var report: AccountConnectionTest.Report? { try? testResult?.get() }

    private var saveStep: AccountConnectionTest.SaveStep {
        AccountConnectionTest.saveStep(hasNewToken: !typedToken.isEmpty, result: testResult)
    }

    private var saveTitle: String {
        if existing == nil { return saveStep == .saveAnyway ? "Add Anyway" : "Add Account" }
        return saveStep == .saveAnyway ? "Save Anyway" : "Save"
    }

    private func save() {
        onSave(provider, host, organization, username, token, expires, commitName, commitEmail)
        dismiss()
    }

    @ViewBuilder
    private func grantLabel(_ grant: AccountConnectionTest.Grant?) -> some View {
        switch grant {
        case .enabled: Label("Enabled", systemImage: "checkmark.circle.fill").foregroundStyle(SemanticColor.added)
        case .missing: Label("Missing", systemImage: "xmark.circle.fill").foregroundStyle(SemanticColor.error)
        case .readable: Label("Can read", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            .help("Only a push can show that it may write")
        case nil: Label("Not known", systemImage: "questionmark.circle").foregroundStyle(.secondary)
            .help("\(HostingAccount.displayName(for: provider)) does not tell")
        }
    }

    private func runConnectionTest(savesWhenFine: Bool) {
        let typed = typedToken
        let saved = keepsToken ? existing : nil
        guard !typed.isEmpty || saved != nil else { return }

        isTesting = true
        testResult = nil
        let store = HostingAccountsModel.shared.store
        let p = provider
        let h = host
        let o = organization
        let u = username
        testTask = Task {
            var effectiveToken = typed
            if typed.isEmpty, let saved {
                do {
                    // Off the main thread: macOS may ask the user first.
                    effectiveToken = try await Task.detached { try store.loadToken(for: saved, interactive: true) }.value ?? ""
                } catch {
                    isTesting = false
                    testResult = .failure(error)
                    return
                }
            }
            let result = await AccountConnectionTest.run(
                provider: p,
                host: h,
                organization: o,
                username: u,
                token: effectiveToken
            )
            isTesting = false
            // The answer is about what was in the fields then.
            guard !Task.isCancelled, p == provider, h == host, o == organization, u == username, typed == typedToken else { return }
            testResult = result.mapError { $0 }
            if case .success(let report) = result, let day = report.expires { expires = day }
            if savesWhenFine, saveStep == .save { save() }
        }
    }
}
