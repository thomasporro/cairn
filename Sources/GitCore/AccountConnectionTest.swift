import Foundation

/// Asks a host whether it accepts a token, for Test Connection. It can prove that the token reads, not that it can push.
public enum AccountConnectionTest {
    public typealias Send = @Sendable (URLRequest) async throws -> HTTPURLResponse

    private enum Answer { case accepted, refused, other(Int) }

    public static func run(
        provider: GitHostingProvider, host: String, organization: String, username: String, token: String,
        send: @escaping Send = AccountConnectionTest.send
    ) async -> Result<String, GitError> {
        let host = HostingAccount.normalizeHost(host.isEmpty ? HostingAccount.defaultHost(for: provider) : host)
        let organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = HostingAccount.displayName(for: provider)
        func fail(_ message: String) -> Result<String, GitError> { .failure(GitError(message: message)) }

        guard !token.isEmpty else { return fail("Enter an access token to test.") }
        let basic = GitCredentialValue(
            username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: token
        ).basicAuthHeader

        @Sendable func ask(_ address: String, _ header: String, _ value: String) async throws -> Answer {
            guard let url = URL(string: address) else { throw GitError(message: "“\(host)” is not a valid host.") }
            var request = URLRequest(url: url)
            request.setValue(value, forHTTPHeaderField: header)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let status = try await send(request).statusCode
            // Azure DevOps answers a bad token with its sign-in page: a redirect or status 203.
            if [203, 401, 403].contains(status) || (300..<400).contains(status) { return .refused }
            return (200..<300).contains(status) ? .accepted : .other(status)
        }

        do {
            let answer: Answer
            switch provider {
            case .azureDevOps:
                let isOwnHost = host.hasSuffix(".visualstudio.com")
                guard isOwnHost || !organization.isEmpty else { return fail("Enter your Azure DevOps organization, such as Contoso, to test.") }
                let name = isOwnHost ? String(host.dropLast(".visualstudio.com".count))
                    : organization.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? organization
                async let code = ask("https://dev.azure.com/\(name)/_apis/git/repositories?api-version=7.1", "Authorization", basic)
                async let graph = ask("https://vssps.dev.azure.com/\(name)/_apis/graph/users?api-version=7.1-preview.1", "Authorization", basic)
                switch try await (code, graph) {
                case (.accepted, .accepted): return .success("This token can read code. Only a push can show that it may write.")
                case (.accepted, _): return .success("This token can read code, but not load team avatars. Enable Graph (Read) for them.")
                case (.refused, .accepted): return fail("This token can’t read code. Enable Code (Read & Write).")
                case (let result, _): answer = result
                }
            case .github:
                let api = host == "github.com" ? "https://api.github.com" : "https://\(host)/api/v3"
                answer = try await ask("\(api)/user", "Authorization", "Bearer \(token)")
            case .gitlab:
                answer = try await ask("https://\(host)/api/v4/user", "PRIVATE-TOKEN", token)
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
            case .accepted: .success("\(service) accepts this token. Only a push can show that it may write.")
            case .refused: fail("\(service) didn’t accept this token. It may be wrong, expired, or lack the permissions above.")
            case .other(let status): fail("\(service) answered with an error (HTTP \(status)).")
            }
        } catch {
            return fail(error.localizedDescription)
        }
    }

    /// Follows no redirect: it could take the token to another server.
    public static let send: Send = { request in
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let response = try await session.data(for: request).1 as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}
