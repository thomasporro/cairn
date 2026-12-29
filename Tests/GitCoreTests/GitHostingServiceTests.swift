import Foundation
@testable import GitCore
import Testing

@Suite("GitHostingService")
struct GitHostingServiceTests {
    @Test("Azure DevOps HTTPS and SSH remotes resolve to web, PR, commit, and avatar URLs")
    func azureDevOps() throws {
        let https = Remote(name: "origin", url: "https://myorg@dev.azure.com/myorg/My%20Project/_git/my-repo")
        #expect(https.visitURL?.absoluteString == "https://dev.azure.com/myorg/My%20Project/_git/my-repo")
        #expect(https.createPullRequestURL(branch: "feature/login")?.absoluteString == "https://dev.azure.com/myorg/My%20Project/_git/my-repo/pullrequestcreate?sourceRef=feature/login")
        #expect(https.commitURL(sha: "abc1234")?.absoluteString == "https://dev.azure.com/myorg/My%20Project/_git/my-repo/commit/abc1234")

        let ctx = try #require(https.hostingContext)
        #expect(ctx.provider == .azureDevOps)
        #expect(ctx.organization == "myorg")
        #expect(ctx.project == "My Project")
        #expect(ctx.repository == "my-repo")

        let scpSSH = Remote(name: "origin", url: "git@ssh.dev.azure.com:v3/myorg/My%20Project/my-repo")
        #expect(scpSSH.visitURL?.absoluteString == "https://dev.azure.com/myorg/My%20Project/_git/my-repo")
        #expect(scpSSH.hostingContext?.provider == .azureDevOps)
        #expect(scpSSH.hostingContext?.organization == "myorg")

        let urlSSH = Remote(name: "origin", url: "ssh://git@ssh.dev.azure.com:22/v3/myorg/project/repo")
        #expect(urlSSH.visitURL?.absoluteString == "https://dev.azure.com/myorg/project/_git/repo")

        let legacySSH = Remote(name: "origin", url: "myorg@vs-ssh.visualstudio.com:v3/myorg/project/repo")
        #expect(legacySSH.visitURL?.absoluteString == "https://myorg.visualstudio.com/project/_git/repo")
        let legacyCtx = try #require(legacySSH.hostingContext)
        #expect(legacyCtx.provider == .azureDevOps)
        #expect(legacyCtx.organization == "myorg")

        // Avatar API endpoints for Azure DevOps
        let lookup = AvatarResolver.providerLookupURL(for: "Alice@Company.com", context: ctx)
        #expect(lookup?.absoluteString == "https://vssps.dev.azure.com/myorg/_apis/identities?searchFilter=General&filterValue=alice@company.com&queryMembership=None&api-version=7.1")

        let graphAvatar = AvatarResolver.azureDevOpsAvatarURL(subjectDescriptor: "aad.abc123", context: ctx)
        #expect(graphAvatar?.absoluteString == "https://dev.azure.com/myorg/_apis/GraphProfile/MemberAvatars/aad.abc123?size=small")

        let legacyLookup = AvatarResolver.providerLookupURL(for: "alice@company.com", context: legacyCtx)
        #expect(legacyLookup?.absoluteString == "https://myorg.vssps.visualstudio.com/_apis/identities?searchFilter=General&filterValue=alice@company.com&queryMembership=None&api-version=7.1")
    }

    @Test("GitHub, GitLab, Bitbucket, Codeberg, Gitea, Gitee, SourceHut, and AWS CodeCommit")
    func majorGitHosts() throws {
        // GitHub
        let gh = Remote(name: "origin", url: "git@github.com:owner/repo.git")
        #expect(gh.visitURL?.absoluteString == "https://github.com/owner/repo")
        #expect(gh.hostingContext?.provider == .github)
        #expect(gh.createPullRequestURL(branch: "feat/a")?.absoluteString == "https://github.com/owner/repo/compare/feat/a?expand=1")
        #expect(gh.commitURL(sha: "deadbeef")?.absoluteString == "https://github.com/owner/repo/commit/deadbeef")

        // GitLab (with nested subgroup)
        let gl = Remote(name: "origin", url: "git@gitlab.com:group/sub/repo.git")
        #expect(gl.visitURL?.absoluteString == "https://gitlab.com/group/sub/repo")
        #expect(gl.hostingContext?.provider == .gitlab)
        #expect(gl.createPullRequestURL(branch: "feat/a")?.absoluteString == "https://gitlab.com/group/sub/repo/-/merge_requests/new?merge_request%5Bsource_branch%5D=feat/a")
        #expect(gl.commitURL(sha: "deadbeef")?.absoluteString == "https://gitlab.com/group/sub/repo/-/commit/deadbeef")
        let glCtx = try #require(gl.hostingContext)
        #expect(AvatarResolver.providerLookupURL(for: "alice@example.com", context: glCtx, size: 128)?.absoluteString == "https://gitlab.com/api/v4/avatar?email=alice@example.com&size=128")

        // Bitbucket Cloud SSH
        let bb = Remote(name: "origin", url: "git@ssh.bitbucket.org:team/repo.git")
        #expect(bb.visitURL?.absoluteString == "https://bitbucket.org/team/repo")
        #expect(bb.hostingContext?.provider == .bitbucket)
        #expect(bb.createPullRequestURL(branch: "feat/a")?.absoluteString == "https://bitbucket.org/team/repo/pull-requests/new?source=feat/a")
        #expect(bb.commitURL(sha: "deadbeef")?.absoluteString == "https://bitbucket.org/team/repo/commits/deadbeef")

        // Codeberg
        let cb = Remote(name: "origin", url: "git@codeberg.org:alice/project.git")
        #expect(cb.visitURL?.absoluteString == "https://codeberg.org/alice/project")
        #expect(cb.hostingContext?.provider == .codeberg)
        #expect(cb.createPullRequestURL(branch: "fix")?.absoluteString == "https://codeberg.org/alice/project/compare/fix?expand=1")
        let cbCtx = try #require(cb.hostingContext)
        #expect(AvatarResolver.providerLookupURL(for: "alice@example.com", context: cbCtx)?.absoluteString == "https://codeberg.org/api/v1/users/search?q=alice@example.com&limit=1")

        // Gitea / Forgejo
        let gitea = Remote(name: "origin", url: "https://forgejo.example.com/org/app.git")
        #expect(gitea.hostingContext?.provider == .gitea)
        #expect(gitea.createPullRequestURL(branch: "dev")?.absoluteString == "https://forgejo.example.com/org/app/compare/dev?expand=1")

        // Gitee
        let gitee = Remote(name: "origin", url: "git@gitee.com:org/app.git")
        #expect(gitee.hostingContext?.provider == .gitee)
        #expect(gitee.createPullRequestURL(branch: "dev")?.absoluteString == "https://gitee.com/org/app/pulls/new?source=dev")

        // SourceHut
        let srht = Remote(name: "origin", url: "git@git.sr.ht:~alice/tool")
        #expect(srht.visitURL?.absoluteString == "https://git.sr.ht/~alice/tool")
        #expect(srht.hostingContext?.provider == .sourcehut)
        #expect(srht.commitURL(sha: "1234")?.absoluteString == "https://git.sr.ht/~alice/tool/commit/1234")

        // AWS CodeCommit
        let aws = Remote(name: "origin", url: "ssh://git-codecommit.us-east-1.amazonaws.com/v1/repos/my-service")
        #expect(aws.visitURL?.absoluteString == "https://us-east-1.console.aws.amazon.com/codesuite/codecommit/repositories/my-service/browse")
        #expect(aws.hostingContext?.provider == .awsCodeCommit)
        #expect(aws.createPullRequestURL(branch: "main")?.absoluteString == "https://us-east-1.console.aws.amazon.com/codesuite/codecommit/repositories/my-service/pull-requests/new")
        #expect(aws.commitURL(sha: "9999")?.absoluteString == "https://us-east-1.console.aws.amazon.com/codesuite/codecommit/repositories/my-service/commit/9999")
    }

    @Test("The page for a new pull request has both branches", arguments: [
        ("https://github.com/o/r.git", "https://github.com/o/r/compare/feat/a%23+1?expand=1"),
        ("git@gitlab.com:g/s/r.git", "https://gitlab.com/g/s/r/-/merge_requests/new?merge_request%5Bsource_branch%5D=feat/a%23%2B1&merge_request%5Btarget_branch%5D=release/1.0"),
        ("https://dev.azure.com/o/p/_git/r", "https://dev.azure.com/o/p/_git/r/pullrequestcreate?sourceRef=feat/a%23%2B1&targetRef=release/1.0"),
        ("git@bitbucket.org:t/r.git", "https://bitbucket.org/t/r/pull-requests/new?source=feat/a%23%2B1&dest=release/1.0"),
        ("https://git.example.gitea.com:3000/o/r", "https://git.example.gitea.com:3000/o/r/compare/release/1.0...feat/a%23+1?expand=1"),
        ("git@gitee.com:o/r.git", "https://gitee.com/o/r/pulls/new?source=feat/a%23%2B1"),
        ("https://git-codecommit.eu-west-1.amazonaws.com/v1/repos/r", "https://eu-west-1.console.aws.amazon.com/codesuite/codecommit/repositories/r/pull-requests/new/refs/heads/release/1.0/.../refs/heads/feat/a%23+1"),
    ])
    func pullRequestPages(remote: String, page: String) {
        #expect(GitHostingService.createPullRequestURL(for: remote, branch: "feat/a#+1", target: "release/1.0")?.absoluteString == page)
    }

    @Test("A fork goes to the repository of the remote named upstream")
    func forkPages() {
        func page(_ fork: String, _ parent: String) -> String? {
            let origin = Remote(name: "origin", url: fork), upstream = Remote(name: "upstream", url: parent)
            let (source, base) = origin.pullRequestEnds(in: [origin, upstream])
            return source.createPullRequestURL(branch: "fix", target: "dev", base: base == source ? nil : base)?.absoluteString
        }
        #expect(page("git@github.com:me/r.git", "https://github.com/o/r") == "https://github.com/me/r/compare/fix?expand=1")
        #expect(page("git@codeberg.org:me/r.git", "https://codeberg.org/o/r") == "https://codeberg.org/o/r/compare/dev...me/r:fix?expand=1")
        #expect(page("git@bitbucket.org:me/r.git", "git@bitbucket.org:o/r.git") == "https://bitbucket.org/me/r/pull-requests/new?source=fix")
        // The same repository by SSH and HTTPS, and one on another host, are no fork.
        #expect(page("git@codeberg.org:o/r.git", "https://codeberg.org/O/r") == "https://codeberg.org/o/r/compare/dev...fix?expand=1")
        #expect(page("git@codeberg.org:me/r.git", "https://github.com/o/r") == "https://codeberg.org/me/r/compare/dev...fix?expand=1")
    }

    @Test("SSH over port 443 has a host name of its own")
    func sshOverHTTPS() {
        #expect(GitHostingService.visitURL(for: "ssh://git@ssh.github.com:443/o/r.git")?.absoluteString == "https://github.com/o/r")
        #expect(GitHostingService.visitURL(for: "ssh://git@altssh.gitlab.com:443/o/r.git")?.absoluteString == "https://gitlab.com/o/r")
    }

    @Test("GitCredential parses output and formats fill requests")
    func gitCredentialParsing() throws {
        let output = """
        protocol=https
        host=dev.azure.com
        username=alice
        password=secret-pat-token
        """
        let cred = try #require(GitCredential.parseOutput(output))
        #expect(cred.username == "alice")
        #expect(cred.password == "secret-pat-token")
        #expect(cred.basicAuthHeader == "Basic YWxpY2U6c2VjcmV0LXBhdC10b2tlbg==")
        #expect(GitCredential.parseOutput("protocol=https\nhost=dev.azure.com\n") == nil)

        let url = try #require(URL(string: "https://dev.azure.com/myorg/project/_git/repo"))
        let req = GitCredential.requestInput(for: url)
        #expect(req == "protocol=https\nhost=dev.azure.com\npath=myorg/project/_git/repo\n\n")
    }

    @Test("A server name from the SSH config leads to the real host")
    func sshAlias() async throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("ssh-alias-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: config) }
        try """
        Host test-alias-work
          HostName github.com
        Host github.com-test-alias
          HostName ssh.github.com
        Host test-alias-inside
          HostName gitlab.example.com
        Host test-alias.example.com test-alias-address
          HostName 10.0.0.5
        """.write(to: config, atomically: true, encoding: .utf8)
        let urls = [
            "git@test-alias-work:owner/repo.git", "ssh://git@github.com-test-alias/owner/repo.git", "git@test-alias-inside:owner/repo",
            "git@test-alias.example.com:owner/repo", "git@test-alias-address:owner/repo", "git@test-alias-unknown:owner/repo",
        ]
        #expect(GitHostingService.hostingContext(for: urls[0]) == nil)
        await SSHAlias.learn(urls, config: config.path)
        #expect(urls.map { GitHostingService.visitURL(for: $0)?.absoluteString } == [
            "https://github.com/owner/repo", "https://github.com/owner/repo", "https://gitlab.example.com/owner/repo",
            "https://test-alias.example.com/owner/repo", "https://test-alias-address/owner/repo", "https://test-alias-unknown/owner/repo",
        ])
        #expect(GitHostingService.hostingContext(for: urls[0])?.webServer == "github.com")
        // The config is for SSH only.
        #expect(GitHostingService.visitURL(for: "https://test-alias-work/owner/repo")?.host() == "test-alias-work")
        #expect(SSHAlias.host(of: "git@-oProxyCommand=x:owner/repo") == nil)
        #expect(SSHAlias.host(of: "git@a$(b):owner/repo") == nil)
    }

    @Test("RemoteCommand validates Azure DevOps SSH URLs with dotted org names")
    func azureRemoteValidation() {
        #expect(RemoteCommand.isValidURL("git@ssh.dev.azure.com:v3/myorg/My%20Project/my-repo"))
        #expect(RemoteCommand.isValidURL("my.org@vs-ssh.visualstudio.com:v3/my.org/project/repo"))
        #expect(RemoteCommand.isValidURL("https://myorg@dev.azure.com/myorg/My%20Project/_git/my-repo"))
    }
}
