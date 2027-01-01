import Foundation

private struct GraphQLErrors: Decodable {
    struct Failure: Decodable { let type: String?, message: String }
    let errors: [Failure]?
}

private struct GraphQLResult<T: Decodable>: Decodable { let data: T }

/// The HTTP of the providers: sign-in, paging, cache and errors. What a host does in its own way is asked of `isAzure`.
struct PullRequestClient: Sendable {
    /// `host` or `host:port`, the only server that gets the token.
    let host: String
    let account: HostingAccount?
    let token: String
    let send: AccountConnectionTest.Send
    var provider = GitHostingProvider.github
    /// Only Azure DevOps has it in the address.
    var organization = ""

    private var isAzure: Bool { provider == .azureDevOps }
    /// Pages of 100.
    static let listPages = 5

    var api: String {
        isAzure ? "https://dev.azure.com/\(organization.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? organization)" : HostingAccount.gitHubAPI(host: host)
    }
    private var graphQL: String { host == "github.com" ? "https://api.github.com/graphql" : "https://\(host)/api/graphql" }

    private final class Answer {
        let etag: String, data: Data, hasMore: Bool
        init(etag: String, data: Data, hasMore: Bool) { (self.etag, self.data, self.hasMore) = (etag, data, hasMore) }
    }
    /// In memory, by account and address: an answer for one account must never reach another. NSCache is thread-safe.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Answer> = {
        let cache = NSCache<NSString, Answer>()
        cache.countLimit = 300
        return cache
    }()

    // MARK: REST

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try decode(await fetch(path, query).data)
    }

    /// The first `pages` pages, fewer once `isEnough`. `items` takes what is wanted out of an answer, which can be nothing.
    func list<Page: Decodable, Item>(
        _ path: String, _ query: [String: String] = [:], pages: Int = listPages,
        until isEnough: ([Item]) -> Bool = { _ in false }, items: (Page) -> [Item]
    ) async throws -> [Item] {
        var all: [Item] = []
        for page in 1...pages {
            // Counts on: the address in the `Link` header could lead the token to another server.
            let place = isAzure ? ["$top": "100", "$skip": "\((page - 1) * 100)"] : ["per_page": "100", "page": "\(page)"]
            let (data, hasMore) = try await fetch(path, query.merging(place) { $1 })
            let found = items(try decode(data))
            all += found
            if !(isAzure ? found.count == 100 : hasMore) || isEnough(all) { break }
        }
        return all
    }

    @discardableResult
    func write(_ method: String, _ path: String, _ body: [String: any Sendable]) async throws -> Data {
        try requireAccount()
        return try await run(method, api + path, body: JSONSerialization.data(withJSONObject: body), isWrite: true).0
    }

    /// Changes a work item of Azure DevOps.
    func patch(_ path: String, _ steps: [[String: any Sendable]]) async throws {
        try requireAccount()
        _ = try await run("PATCH", api + path, body: JSONSerialization.data(withJSONObject: steps), isWrite: true)
    }

    private func fetch(_ path: String, _ query: [String: String]) async throws -> (data: Data, hasMore: Bool) {
        var parts = URLComponents()
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A `+` in a branch name would be read as a space.
        let text = (parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        let address = api + path + (text.isEmpty ? "" : "?\(text)")
        let key = "\(account?.id.uuidString ?? "") \(address)" as NSString
        let known = Self.cache.object(forKey: key)
        let (data, response) = try await run("GET", address, etag: known?.etag)
        // A 304 does not count against the rate limit.
        if let known, response.statusCode == 304 { return (known.data, known.hasMore) }
        let hasMore = response.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true
        if let etag = response.value(forHTTPHeaderField: "ETag") {
            Self.cache.setObject(Answer(etag: etag, data: data, hasMore: hasMore), forKey: key)
        }
        return (data, hasMore)
    }

    func decode<T: Decodable>(_ data: Data, as type: T.Type = T.self) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer(), text = try value.decode(String.self)
            // Azure DevOps writes up to seven digits after the seconds.
            guard let date = try? Date(text.replacing(/\.\d+/, with: ""), strategy: .iso8601) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: text)
            }
            return date
        }
        do { return try decoder.decode(T.self, from: data) } catch {
            throw GitError(message: "Cairn didn’t understand the answer of \(host).")
        }
    }

    // MARK: GraphQL

    /// Only for what REST does not have. GitHub answers it with an account only.
    func query<T: Decodable>(_ text: String, _ variables: [String: any Sendable]) async throws -> T {
        try requireAccount()
        let body = try JSONSerialization.data(withJSONObject: ["query": text, "variables": variables])
        let (data, response) = try await run("POST", graphQL, body: body, isWrite: text.hasPrefix("mutation"))
        // Its errors come with status 200.
        if let failure = try decode(data, as: GraphQLErrors.self).errors?.first {
            throw switch failure.type {
            case "NOT_FOUND": PullRequestError.notFound
            case "FORBIDDEN", "INSUFFICIENT_SCOPES": PullRequestError.missingPermission("", message: failure.message)
            case "RATE_LIMITED", "RATE_LIMIT": PullRequestError.rateLimited(until: Self.resetDate(response))
            default: PullRequestError.validation(message: failure.message)
            }
        }
        return try decode(data, as: GraphQLResult<T>.self).data
    }

    // MARK: Requests

    func requireAccount() throws {
        guard account == nil else { return }
        throw noAccount
    }

    private var noAccount: AccountSignInError {
        let account = isAzure ? HostingAccount(provider: provider, host: HostingAccount.defaultHost(for: provider), organization: organization)
            : HostingAccount(provider: provider, host: host)
        return AccountSignInError(reason: .noAccount, account: account, host: host)
    }

    private func run(_ method: String, _ address: String, body: Data? = nil, etag: String? = nil, isWrite: Bool = false) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        // The newest preview of what has no final version yet.
        let isPreview = ["/_apis/connectionData", "/_apis/policy/", "/_apis/wit/tags"].contains { address.contains($0) }
        let version = isAzure ? "\(address.contains("?") ? "&" : "?")api-version=\(isPreview ? "7.1-preview" : "7.1")" : ""
        guard let url = URL(string: address + version) else { throw GitError(message: "“\(host)” is not a valid host.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(isAzure ? "application/json" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        if !isAzure { request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version") }
        // See `patch`.
        let isPatch = isAzure && body?.first == UInt8(ascii: "[")
        if body != nil { request.setValue(isPatch ? "application/json-patch+json" : "application/json", forHTTPHeaderField: "Content-Type") }
        if account != nil {
            request.setValue(isAzure ? GitCredentialValue(username: "", password: token).basicAuthHeader : "Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        var (data, response) = try await answer(to: request, isWrite: isWrite)
        // A renamed repository has moved, but only follow it on the same server: the request has the token.
        let status = response.statusCode
        if (status == 301 && method == "GET") || status == 307 || status == 308,
           let target = response.value(forHTTPHeaderField: "Location").flatMap({ URL(string: $0, relativeTo: url)?.absoluteURL }),
           target.scheme == url.scheme, target.host == url.host, target.port == url.port {
            request.url = target
            (data, response) = try await answer(to: request, isWrite: isWrite)
        }
        // Azure DevOps sends its sign-in page with 203.
        if ((200..<300).contains(response.statusCode) && !(isAzure && response.statusCode == 203)) || (response.statusCode == 304 && etag != nil) {
            if let account { AccountSignIn.setRefused(false, account, at: [api]) }
            return (data, response)
        }
        throw failure(data, response)
    }

    private func answer(to request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse) {
        do { return try await send(request) } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .networkConnectionLost where isWrite, .timedOut where isWrite: throw PullRequestError.unconfirmed
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut:
                throw PullRequestError.offline
            default: throw error
            }
        }
    }

    private func failure(_ data: Data, _ response: HTTPURLResponse) -> any Error {
        let status = response.statusCode
        func header(_ name: String) -> String? { response.value(forHTTPHeaderField: name) }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // `errors` has plain texts or objects, some with only a field and a code, as "head" and "invalid" for a missing branch.
        let details = (body?["errors"] as? [Any] ?? []).compactMap { item -> String? in
            guard let item = item as? [String: Any] else { return item as? String }
            if let text = item["message"] as? String { return text }
            guard let field = item["field"] as? String, let code = item["code"] as? String else { return nil }
            return "\(field): \(code)"
        }
        let message = ([body?["message"] as? String].compactMap(\.self) + details).joined(separator: "\n")

        if isAzure {
            let isSignIn = status == 203 || status == 401 || (300..<400).contains(status)
            // Without the permission for work items or teams the token is still good for pull requests.
            if isSignIn, account != nil, response.url.map({ !$0.path().contains("/_apis/git/") && !$0.path().hasSuffix("/_apis/connectionData") }) == true {
                return PullRequestError.missingPermission("", message: message)
            }
            if isSignIn { return refused }
            // Most are about something else than new commits, such as a pull request that is there already.
            if status == 409, (body?["typeKey"] as? String)?.contains("Stale") != true { return PullRequestError.validation(message: message) }
            if status == 503, header("retry-after") != nil { return PullRequestError.rateLimited(until: Self.resetDate(response)) }
        }
        switch status {
        case 401: return refused
        case 403, 429:
            if status == 429 || header("x-ratelimit-remaining") == "0" || header("retry-after") != nil || message.localizedCaseInsensitiveContains("rate limit") {
                return PullRequestError.rateLimited(until: Self.resetDate(response))
            }
            // Both headers also come with other refusals, such as an archived repository or single sign-on.
            func scopes(_ name: String) -> Set<String>? {
                header(name).map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }
            }
            var needed = ""
            if let own = scopes("x-oauth-scopes"), let accepted = scopes("x-accepted-oauth-scopes") {
                if own.isDisjoint(with: accepted) { needed = accepted.sorted().joined(separator: ", ") }
            } else if message.isEmpty || message.contains("not accessible by") {
                needed = header("x-accepted-github-permissions") ?? ""
            }
            return PullRequestError.missingPermission(needed, message: message)
        case 404: return PullRequestError.notFound
        case 409: return PullRequestError.conflict(message: message)
        case 400, 405, 422: return PullRequestError.validation(message: message.isEmpty ? "The host refused the request." : message)
        default: return PullRequestError.server(status: status)
        }
    }

    private var refused: AccountSignInError {
        guard let account else { return noAccount }
        AccountSignIn.setRefused(true, account, at: [api])
        return AccountSignInError(reason: .rejected, account: account, host: host)
    }

    /// GitHub asks for a minute when it gives no time.
    private static func resetDate(_ response: HTTPURLResponse) -> Date {
        if let seconds = response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) { return .now + seconds }
        if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0",
           let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init) { return Date(timeIntervalSince1970: reset) }
        return .now + 60
    }
}
