import Foundation

/// Asks a host whether it accepts a token, for Test Connection. It can prove that the token reads, not that it can push.
public enum AccountConnectionTest {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// What the host told about one of `HostingAccount.tokenPermissions`.
    public enum Grant: Sendable {
        case enabled, missing
        /// It can read. Whether it can write shows only when it does.
        case readable
    }

    public struct Report: Sendable {
        public let message: String
        /// The end of the token as `HostingAccount.expires` keeps it, from hosts that tell it.
        public var expires: String?
        /// By the name of the permission, without those the host does not tell.
        public var grants: [String: Grant] = [:]

        public init(message: String, expires: String? = nil, grants: [String: Grant] = [:]) {
            self.message = message
            self.expires = expires
            self.grants = grants
        }
    }

    /// What the Add or Save button of the account sheet does.
    public enum SaveStep: Sendable { case check, save, saveAnyway }

    /// A new token is checked first. `result` is of the last check, nil after a change of the fields.
    public static func saveStep(hasNewToken: Bool, result: Result<Report, any Error>?) -> SaveStep {
        switch result {
        case nil: hasNewToken ? .check : .save
        case .success(let report): report.grants.values.contains(.missing) ? .saveAnyway : .save
        case .failure: hasNewToken ? .saveAnyway : .save
        }
    }

    private enum Answer { case accepted, refused, other(Int) }

    public static func run(
        provider: GitHostingProvider, host: String, organization: String, username: String, token: String,
        send: @escaping Send = AccountConnectionTest.send
    ) async -> Result<Report, GitError> {
        let host = HostingAccount.normalizeHost(host.isEmpty ? HostingAccount.defaultHost(for: provider) : host)
        let organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = HostingAccount.displayName(for: provider)
        func fail(_ message: String) -> Result<Report, GitError> { .failure(GitError(message: message)) }

        guard !token.isEmpty else { return fail("Enter an access token to test.") }
        // These are tested on the public service, which must not get the token of a company's own server.
        let isPublic = host == HostingAccount.defaultHost(for: provider) || (provider == .azureDevOps && host.hasSuffix(".visualstudio.com"))
        guard isPublic || (provider != .azureDevOps && provider != .bitbucket) else {
            return fail("Cairn can’t test \(service) on your own server.")
        }
        let basic = GitCredentialValue(
            username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: token
        ).basicAuthHeader

        @Sendable func request(_ address: String, _ header: String, _ value: String) async throws -> (Data, HTTPURLResponse) {
            guard let url = URL(string: address) else { throw GitError(message: "“\(host)” is not a valid host.") }
            var request = URLRequest(url: url)
            request.setValue(value, forHTTPHeaderField: header)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            return try await send(request)
        }
        @Sendable func verdict(_ status: Int) -> Answer {
            if isRefusal(status) { return .refused }
            return (200..<300).contains(status) ? .accepted : .other(status)
        }
        @Sendable func ask(_ address: String, _ header: String, _ value: String) async throws -> Answer {
            try await verdict(request(address, header, value).1.statusCode)
        }

        do {
            let answer: Answer
            var expires: String?, grants: [String: Grant] = [:]
            switch provider {
            case .azureDevOps:
                let isOwnHost = host.hasSuffix(".visualstudio.com")
                guard isOwnHost || !organization.isEmpty else { return fail("Enter your Azure DevOps organization, such as Contoso, to test.") }
                let name = isOwnHost ? String(host.dropLast(".visualstudio.com".count))
                    : organization.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? organization
                async let code = ask("https://dev.azure.com/\(name)/_apis/git/repositories?api-version=7.1", "Authorization", basic)
                async let graph = ask("https://vssps.dev.azure.com/\(name)/_apis/graph/users?api-version=7.1-preview.1", "Authorization", basic)
                switch try await (code, graph) {
                case (.accepted, .accepted): return .success(Report(message: "This token can read code. Only a push can show that it may write.",
                    grants: ["Code (Read & Write)": .readable, "Graph (Read)": .enabled]))
                case (.accepted, let graph):
                    var grants = ["Code (Read & Write)": Grant.readable]
                    if case .refused = graph { grants["Graph (Read)"] = .missing }
                    return .success(Report(message: "This token can read code, but not load team avatars. Enable Graph (Read) for them.", grants: grants))
                case (.refused, .accepted): return fail("This token can’t read code. Enable Code (Read & Write).")
                case (let result, _): answer = result
                }
            case .github:
                let api = HostingAccount.gitHubAPI(host: host)
                let response = try await request("\(api)/user", "Authorization", "Bearer \(token)").1
                answer = verdict(response.statusCode)
                expires = response.value(forHTTPHeaderField: "github-authentication-token-expiration").flatMap(HostingAccount.day(fromGitHubHeader:))
                if case .accepted = answer {
                    grants = token.hasPrefix("github_pat_")
                        ? await gitHubGrants(api: api) { try await request($0, "Authorization", "Bearer \(token)") }
                        : response.value(forHTTPHeaderField: "X-OAuth-Scopes").map(Self.gitHubGrants(scopes:)) ?? [:]
                }
            case .gitlab:
                answer = try await ask("https://\(host)/api/v4/user", "PRIVATE-TOKEN", token)
                if case .accepted = answer,
                   let (data, response) = try? await request("https://\(host)/api/v4/personal_access_tokens/self", "PRIVATE-TOKEN", token),
                   response.statusCode == 200 {
                    expires = HostingAccount.day(fromGitLab: data)
                    grants = gitLabGrants(data)
                }
            case .bitbucket:
                answer = try await ask("https://api.bitbucket.org/2.0/user", "Authorization", basic)
            case .codeberg, .gitea:
                answer = try await ask("https://\(host)/api/v1/user", "Authorization", "token \(token)")
            case .gitee:
                answer = try await ask("https://\(host)/api/v5/user", "Authorization", "token \(token)")
            case .sourcehut, .awsCodeCommit:
                return fail("Cairn can’t test this service.")
            }
            return switch answer {
            case .accepted: .success(Report(message: message(service: service, provider: provider, grants: grants), expires: expires, grants: grants))
            case .refused: fail("\(service) didn’t accept this token. It may be wrong, expired, or lack the permissions above.")
            case .other(let status): fail("\(service) answered with an error (HTTP \(status)).")
            }
        } catch {
            return fail(error.localizedDescription)
        }
    }

    // MARK: Permissions

    private static func message(service: String, provider: GitHostingProvider, grants: [String: Grant]) -> String {
        let names = HostingAccount.tokenPermissions(for: provider).map(\.name)
        let missing = names.filter { grants[$0] == .missing }
        if !missing.isEmpty { return "\(service) accepts this token, but it lacks \(missing.formatted(.list(type: .and)))." }
        if names.allSatisfy({ grants[$0] == .enabled }) { return "\(service) accepts this token, and it has every permission." }
        return "\(service) accepts this token. Only a push can show that it may write."
    }

    /// A classic token has scopes, which GitHub lists.
    static func gitHubGrants(scopes header: String) -> [String: Grant] {
        let scopes = Set(header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        var grants: [String: Grant] = ["Workflows (Read and write)": scopes.contains("workflow") ? .enabled : .missing]
        // `public_repo` is enough for public repositories, and nobody knows which ones the user has in mind.
        if !scopes.contains("public_repo") || scopes.contains("repo") {
            for name in ["Contents (Read and write)", "Pull requests (Read and write)", "Commit statuses (Read)"] {
                grants[name] = scopes.contains("repo") ? .enabled : .missing
            }
        }
        return grants
    }

    /// GitHub does not list the permissions of a fine-grained token, so read something with each. Only a private
    /// repository tells: everyone can read a public one. Never tries to write, so Workflows stays unknown.
    private static func gitHubGrants(
        api: String, get: @escaping @Sendable (String) async throws -> (Data, HTTPURLResponse)
    ) async -> [String: Grant] {
        struct Repository: Decodable { let full_name: String, default_branch: String }
        guard let (data, response) = try? await get("\(api)/user/repos?visibility=private&sort=pushed&per_page=1"), response.statusCode == 200,
              let repository = (try? JSONDecoder().decode([Repository].self, from: data))?.first,
              let branch = repository.default_branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return [:] }
        let root = "\(api)/repos/\(repository.full_name)"
        @Sendable func grant(_ path: String, _ allowed: Grant) async -> Grant? {
            guard let (data, response) = try? await get(root + path) else { return nil }
            if response.statusCode == 200 { return allowed }
            // Any other refusal, such as a rate limit, says nothing about the permission.
            let isMissing = response.statusCode == 403 && String(decoding: data, as: UTF8.self).contains("not accessible by personal access token")
            return isMissing ? .missing : nil
        }
        async let contents = grant("/commits?per_page=1", .readable)
        async let pulls = grant("/pulls?per_page=1", .readable)
        async let statuses = grant("/commits/\(branch)/status", .enabled)
        var grants: [String: Grant] = [:]
        grants["Contents (Read and write)"] = await contents
        grants["Pull requests (Read and write)"] = await pulls
        grants["Commit statuses (Read)"] = await statuses
        return grants
    }

    private static func gitLabGrants(_ data: Data) -> [String: Grant] {
        struct Token: Decodable { let scopes: [String]? }
        guard let scopes = (try? JSONDecoder().decode(Token.self, from: data))?.scopes, !scopes.isEmpty else { return [:] }
        func grant(_ names: [String]) -> Grant { names.contains(where: scopes.contains) ? .enabled : .missing }
        return ["write_repository": grant(["write_repository", "api"]), "read_user": grant(["read_user", "read_api", "api"])]
    }

    /// Azure DevOps answers a bad token with its sign-in page: a redirect or status 203.
    static func isRefusal(_ status: Int) -> Bool { [203, 401, 403].contains(status) || (300..<400).contains(status) }

    /// Follows no redirect: it could take the token to another server.
    public static let send: Send = { request in
        let config = URLSessionConfiguration.ephemeral
        // Merging a large pull request takes a host longer than reading.
        config.timeoutIntervalForRequest = [nil, "GET"].contains(request.httpMethod) ? 8 : 60
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, answer) = try await session.data(for: request)
        guard let response = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
