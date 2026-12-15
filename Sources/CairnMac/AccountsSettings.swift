import GitCore
import SwiftUI

/// Settings > Accounts: configure Personal Access Tokens for Azure DevOps, GitHub, GitLab,
/// Bitbucket, Codeberg, Gitea/Forgejo, and Gitee (tokens stored in macOS Keychain).
struct AccountsSettings: View {
    @Bindable private var model = HostingAccountsModel.shared
    @State private var isAdding = false
    @State private var editingAccount: HostingAccount?
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if model.accounts.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("No hosting accounts configured")
                        .font(.callout.weight(.medium))
                    Text("Add a Personal Access Token for Azure DevOps, GitHub, GitLab, or other Git hosts to load private team avatars. Tokens are stored securely in macOS Keychain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Space.xs)
            } else {
                ForEach(model.accounts) { account in
                    HStack(spacing: Space.sm) {
                        Image(systemName: Self.symbol(for: account.provider))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: Layout.settingsIconBadgeSize, height: Layout.settingsIconBadgeSize)
                            .background(
                                Self.badgeColor(for: account.provider).gradient,
                                in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.displayTitle)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(account.displaySubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        if model.hasToken(for: account) {
                            Image(systemName: "key.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Token stored in Keychain")
                        }

                        Button("Edit…") {
                            editingAccount = account
                        }
                        .controlSize(.small)

                        Button(role: .destructive) {
                            model.delete(account)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove account")
                        .accessibilityLabel("Remove \(account.displayTitle)")
                    }
                    .padding(.vertical, 2)
                }
            }

            HStack {
                Button("Add Account…") {
                    isAdding = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()
            }
        } header: {
            Text("Git Hosting Accounts")
        } footer: {
            Text("When a repository matches an account here, Cairn uses its Keychain token first before falling back to Git's credential helper.")
        }

        if let errorMessage {
            Section {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                    .font(.caption)
            }
        }
        EmptyView()
            .sheet(isPresented: $isAdding) {
                AccountEditorSheet(existing: nil) { provider, host, org, username, token in
                    do {
                        try model.add(
                            provider: provider,
                            host: host,
                            organization: org,
                            username: username,
                            token: token
                        )
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .sheet(item: $editingAccount) { account in
                AccountEditorSheet(existing: account) { provider, host, org, username, token in
                    do {
                        try model.update(
                            account,
                            provider: provider,
                            host: host,
                            organization: org,
                            username: username,
                            newToken: token.isEmpty ? nil : token
                        )
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
    }

    private static func symbol(for provider: GitHostingProvider) -> String {
        switch provider {
        case .azureDevOps: "cloud.fill"
        case .github: "chevron.left.forwardslash.chevron.right"
        case .gitlab: "flame.fill"
        case .bitbucket: "shippingbox.fill"
        case .codeberg: "mountain.2.fill"
        case .gitea: "cup.and.saucer.fill"
        case .gitee: "globe.asia.australia.fill"
        case .sourcehut, .awsCodeCommit: "server.rack"
        }
    }

    private static func badgeColor(for provider: GitHostingProvider) -> Color {
        switch provider {
        case .azureDevOps: .blue
        case .github: .primary
        case .gitlab: .orange
        case .bitbucket: .indigo
        case .codeberg: .teal
        case .gitea: .green
        case .gitee: .red
        case .sourcehut, .awsCodeCommit: .gray
        }
    }
}

private struct AccountEditorSheet: View {
    let existing: HostingAccount?
    let onSave: (GitHostingProvider, String, String, String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var provider: GitHostingProvider
    @State private var host: String
    @State private var organization: String
    @State private var username: String
    @State private var token: String = ""
    @State private var isTesting = false
    @State private var testResult: Result<String, Error>?

    init(
        existing: HostingAccount?,
        onSave: @escaping (GitHostingProvider, String, String, String, String) -> Void
    ) {
        self.existing = existing
        self.onSave = onSave
        let initialProvider = existing?.provider ?? .azureDevOps
        _provider = State(initialValue: initialProvider)
        _host = State(initialValue: existing?.host ?? HostingAccount.defaultHost(for: initialProvider))
        _organization = State(initialValue: existing?.organization ?? "")
        _username = State(initialValue: existing?.username ?? "")
    }

    private var canSave: Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return false }
        if existing == nil {
            return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Service", selection: $provider) {
                        ForEach(HostingAccount.supportedProviders, id: \.self) { item in
                            Text(HostingAccount.displayName(for: item)).tag(item)
                        }
                    }
                    .onChange(of: provider) { oldValue, newValue in
                        if host.isEmpty || host == HostingAccount.defaultHost(for: oldValue) {
                            host = HostingAccount.defaultHost(for: newValue)
                        }
                        testResult = nil
                    }

                    TextField("Host", text: $host, prompt: Text(HostingAccount.defaultHost(for: provider)))

                    if provider == .azureDevOps {
                        TextField("Organization", text: $organization, prompt: Text("e.g. Contoso (optional)"))
                    }

                    TextField("Username", text: $username, prompt: Text("Optional (email or username)"))

                    SecureField(
                        "Personal Access Token",
                        text: $token,
                        prompt: Text(existing == nil ? "Paste token" : "Leave blank to keep existing token")
                    )

                    Text(HostingAccount.tokenHelp(for: provider))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let testResult {
                    Section {
                        switch testResult {
                        case .success(let message):
                            Label(message, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(SemanticColor.added)
                                .font(.caption)
                        case .failure(let error):
                            Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(SemanticColor.warning)
                                .font(.caption)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack(spacing: Space.sm) {
                Button("Test Connection") {
                    runConnectionTest()
                }
                .disabled(isTesting || (token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && existing == nil))

                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button(existing == nil ? "Add Account" : "Save") {
                    onSave(provider, host, organization, username, token)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(Space.md)
        }
        .frame(width: Layout.sheetWidth)
    }

    private func runConnectionTest() {
        let effectiveToken: String
        if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            effectiveToken = token
        } else if let existing, let stored = HostingAccountsModel.shared.store.loadToken(for: existing.id) {
            effectiveToken = stored
        } else {
            return
        }

        isTesting = true
        testResult = nil
        let p = provider
        let h = host
        let o = organization
        let u = username
        Task {
            let result = await HostingAccountsModel.testConnection(
                provider: p,
                host: h,
                organization: o,
                username: u,
                token: effectiveToken
            )
            isTesting = false
            testResult = result
        }
    }
}
