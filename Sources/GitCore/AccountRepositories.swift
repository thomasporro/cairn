import Foundation

/// A repository on a host, for the list in the Clone sheet.
public struct HostedRepository: Identifiable, Hashable, Sendable {
    public let name: String
    /// Its owner, or its project on Azure DevOps.
    public let group: String
    public let httpsURL: String
    public let sshURL: String?
    public let isPrivate: Bool

    public var id: String { httpsURL }

    /// nil when the answer of the host is not safe to hand to git: the name becomes a folder and an argument.
    init?(name: String, group: String, httpsURL: String, sshURL: String?, isPrivate: Bool = false, account: HostingAccount) {
        // Azure DevOps names can have spaces.
        let httpsURL = httpsURL.replacingOccurrences(of: " ", with: "%20")
        guard !name.isEmpty, !name.hasPrefix("-"), !name.contains("/"), name != ".", name != "..",
              let host = HostingAccount.httpsHost(of: httpsURL), account.covers(host: host) else { return nil }
        self.name = name
        self.group = group
        self.httpsURL = httpsURL
        self.isPrivate = isPrivate
        let sshURL = sshURL?.replacingOccurrences(of: " ", with: "%20")
        self.sshURL = sshURL.flatMap { !$0.hasPrefix("-") && !$0.contains("::") && RemoteCommand.isValidURL($0) ? $0 : nil }
    }

    /// Every word of the filter is somewhere in the group or name.
    public func matches(_ filter: String) -> Bool {
        filter.split(whereSeparator: \.isWhitespace).allSatisfy { "\(group)/\(name)".localizedCaseInsensitiveContains($0) }
    }
}

/// The repositories an account can reach.
public enum AccountRepositories {
    public static func canList(_ provider: GitHostingProvider) -> Bool { provider == .github || provider == .azureDevOps }

    /// Calls `onPage` as the pages arrive. Cancelling the task stops it.
    public static func load(
        for account: HostingAccount, token: String, send: @escaping AccountConnectionTest.Send = AccountConnectionTest.send,
        onPage: @MainActor ([HostedRepository]) async -> Void
    ) async throws {
        switch account.provider {
        case .github:
            struct Repository: Decodable {
                struct Owner: Decodable { let login: String }
                let name: String, owner: Owner, clone_url: String, ssh_url: String?, `private`: Bool?
            }
            let api = account.host == "github.com" ? "https://api.github.com" : "https://\(account.host)/api/v3"
            var page = 1, hasMore = true
            while hasMore {
                let (list, response): ([Repository], _) = try await get(
                    "\(api)/user/repos?per_page=100&sort=pushed&page=\(page)", authorization: "Bearer \(token)", account: account, send: send
                )
                await onPage(list.compactMap {
                    HostedRepository(
                        name: $0.name, group: $0.owner.login, httpsURL: $0.clone_url, sshURL: $0.ssh_url,
                        isPrivate: $0.private == true, account: account
                    )
                })
                // Counts on: the address in the header could lead the token to another server.
                hasMore = !list.isEmpty && response.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true
                page += 1
            }
        case .azureDevOps:
            struct Answer: Decodable {
                struct Project: Decodable { let name: String, visibility: String? }
                struct Repository: Decodable {
                    let name: String, project: Project, remoteUrl: String?, sshUrl: String?, isDisabled: Bool?
                }
                let value: [Repository]
            }
            let isOwnHost = account.host.hasSuffix(".visualstudio.com")
            guard isOwnHost || !account.organization.isEmpty else { throw GitError(message: "Enter the organization of this account first.") }
            let organization = account.organization.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? account.organization
            // One answer has the repositories of every project.
            let (answer, _): (Answer, _) = try await get(
                "https://\(account.host)\(isOwnHost ? "" : "/\(organization)")/_apis/git/repositories?api-version=7.1",
                authorization: GitCredentialValue(username: account.username, password: token).basicAuthHeader, account: account, send: send
            )
            let list = answer.value.filter { $0.isDisabled != true }.compactMap { item in
                item.remoteUrl.flatMap {
                    HostedRepository(
                        name: item.name, group: item.project.name, httpsURL: $0, sshURL: item.sshUrl,
                        isPrivate: item.project.visibility == "private", account: account
                    )
                }
            }
            await onPage(list.sorted {
                let order = $0.group.localizedStandardCompare($1.group)
                return order == .orderedSame ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : order == .orderedAscending
            })
        default:
            throw GitError(message: "Cairn can’t list the repositories of this service.")
        }
    }

    private static func get<T: Decodable>(
        _ address: String, authorization: String, account: HostingAccount, send: AccountConnectionTest.Send
    ) async throws -> (T, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let url = URL(string: address) else { throw GitError(message: "“\(account.host)” is not a valid host.") }
        var request = URLRequest(url: url)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await send(request)
        let status = response.statusCode, service = HostingAccount.displayName(for: account.provider)
        if AccountConnectionTest.isRefusal(status) { throw AccountSignInError(reason: .rejected, account: account, host: account.host) }
        guard (200..<300).contains(status) else { throw GitError(message: "\(service) answered with an error (HTTP \(status)).") }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw GitError(message: "Cairn didn’t understand the answer of \(service).")
        }
        return (value, response)
    }
}
