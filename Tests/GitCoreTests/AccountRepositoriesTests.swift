import Foundation
import os
import Testing
@testable import GitCore

/// The answers have the shape of the real ones, with invented names.
@MainActor struct AccountRepositoriesTests {
    private let gitHub = HostingAccount(provider: .github)
    private let azure = HostingAccount(provider: .azureDevOps, organization: "Contoso")

    private func load(
        _ account: HostingAccount, status: Int = 200, answer: @escaping @Sendable (URL) -> (String, [String: String])
    ) async throws -> (pages: [[HostedRepository]], requests: [URLRequest]) {
        let requests = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
        var pages: [[HostedRepository]] = []
        try await AccountRepositories.load(for: account, token: "t") { request in
            requests.withLock { $0.append(request) }
            let (body, headers) = answer(request.url!)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        } onPage: { pages.append($0) }
        return (pages, requests.withLock { $0 })
    }

    private nonisolated static func gitHubRepository(_ owner: String, _ name: String, host: String = "github.com") -> String {
        #"{"name": "\#(name)", "owner": {"login": "\#(owner)"}, "clone_url": "https://\#(host)/\#(owner)/\#(name).git", "ssh_url": "git@\#(host):\#(owner)/\#(name).git", "private": \#(owner == "contoso")}"#
    }

    @Test func gitHubLoadsEveryPageFromItsOwnServer() async throws {
        let (pages, requests) = try await load(gitHub) { url in
            url.query()?.contains("page=1") == true && url.query()?.hasSuffix("page=1") == true
                ? ("[\(Self.gitHubRepository("alex", "app"))]", ["Link": "<https://evil.example/next>; rel=\"next\""])
                : ("[\(Self.gitHubRepository("contoso", "web"))]", ["Link": "<https://api.github.com/x>; rel=\"prev\""])
        }
        #expect(pages.map { $0.map(\.name) } == [["app"], ["web"]])
        #expect(pages.map { $0.map(\.isPrivate) } == [[false], [true]])
        #expect(pages.last?.first?.sshURL == "git@github.com:contoso/web.git")
        #expect(requests.allSatisfy { $0.url?.host() == "api.github.com" && $0.value(forHTTPHeaderField: "Authorization") == "Bearer t" })
    }

    @Test func azureListsProjectsWithoutDisabledRepositories() async throws {
        let (pages, requests) = try await load(azure) { _ in ("""
        {"count": 3, "value": [
          {"name": "Web Shop", "project": {"name": "My Project", "visibility": "private"}, "remoteUrl": "https://Contoso@dev.azure.com/Contoso/My%20Project/_git/Web%20Shop",
           "sshUrl": "git@ssh.dev.azure.com:v3/Contoso/My%20Project/Web%20Shop"},
          {"name": "old", "project": {"name": "Archive"}, "isDisabled": true, "remoteUrl": "https://dev.azure.com/Contoso/Archive/_git/old"},
          {"name": "api", "project": {"name": "Backend"}, "isDisabled": false, "remoteUrl": "https://Contoso@dev.azure.com/Contoso/Back end/_git/api"}
        ]}
        """, [:]) }
        let list = try #require(pages.first)
        #expect(list.map(\.isPrivate) == [false, true])
        #expect(list.map(\.group) == ["Backend", "My Project"])
        #expect(list[0].httpsURL == "https://Contoso@dev.azure.com/Contoso/Back%20end/_git/api")
        #expect(list[1].name == "Web Shop" && list[1].sshURL == "git@ssh.dev.azure.com:v3/Contoso/My%20Project/Web%20Shop")
        #expect(requests.map { $0.url?.absoluteString } == ["https://dev.azure.com/Contoso/_apis/git/repositories?api-version=7.1"])
    }

    @Test func errorsNameTheAccountOrTheStatus() async {
        await #expect { _ = try await load(gitHub, status: 401) { _ in ("{}", [:]) } } throws: { ($0 as? AccountSignInError)?.reason == .rejected }
        await #expect { _ = try await load(azure, status: 203) { _ in ("<html>", [:]) } } throws: { ($0 as? AccountSignInError)?.reason == .rejected }
        await #expect { _ = try await load(gitHub, status: 500) { _ in ("", [:]) } } throws: { "\($0)".contains("HTTP 500") }
        await #expect { _ = try await load(gitHub) { _ in ("<html>", [:]) } } throws: { "\($0)".contains("didn’t understand") }
        await #expect { _ = try await load(HostingAccount(provider: .azureDevOps)) { _ in ("{}", [:]) } } throws: { "\($0)".contains("organization") }
    }

    @Test(arguments: ["--upload-pack=x", "..", "a/b", ""])
    func namesThatAreNotAFolderAreLeftOut(name: String) {
        #expect(HostedRepository(name: name, group: "g", httpsURL: "https://github.com/g/a", sshURL: nil, account: gitHub) == nil)
    }

    @Test func addressesOfOtherServersAreLeftOut() {
        #expect(HostedRepository(name: "a", group: "g", httpsURL: "https://evil.example/g/a", sshURL: nil, account: gitHub) == nil)
        let repository = HostedRepository(name: "a", group: "g", httpsURL: "https://github.com/g/a", sshURL: "ext::sh -c x", account: gitHub)
        #expect(repository != nil && repository?.sshURL == nil)
    }

    @Test func theFilterFindsEveryWordInGroupAndName() throws {
        let repository = try #require(HostedRepository(name: "Web Shop", group: "My Project", httpsURL: "https://github.com/g/a", sshURL: nil, account: gitHub))
        for filter in ["", "shop", "proj web", "project/web"] { #expect(repository.matches(filter)) }
        #expect(!repository.matches("web api"))
    }
}
