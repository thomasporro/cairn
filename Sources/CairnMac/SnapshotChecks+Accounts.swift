import Foundation
import GitCore

/// Signing in with accounts: real git, this app as its credential helper, and `tools/git-https-server.py`.
extension SnapshotChecks {
    static func checkAccountSignIn() async {
        let name = "accounts sign in"
        guard let script = ProcessInfo.processInfo.environment["CAIRN_GIT_SERVER"] else {
            return report(name, "no CAIRN_GIT_SERVER, run tools/snap.sh")
        }
        do {
            let root = URL(fileURLWithPath: "/tmp/Cairn-seed-accounts")
            try? FileManager.default.removeItem(at: root)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for path in ["contoso/app.git", "contoso/lib.git"] {
                _ = try await Git.run(["init", "--bare", "--initial-branch=main", path], in: root)
                _ = try await Git.run(["config", "http.receivepack", "true"], in: root.appendingPathComponent(path))
            }
            let server = Process(), port = Pipe(), life = Pipe()
            server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            server.arguments = ["PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "python3", script, root.path]
            server.standardOutput = port
            server.standardInput = life
            try server.run()
            defer { server.terminate() }
            let number = String(decoding: port.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard Int(number) != nil else { return report(name, "the server did not start") }
            setenv("GIT_SSL_NO_VERIFY", "true", 1)
            defer {
                unsetenv("GIT_SSL_NO_VERIFY")
                AccountPrompts.testAnswer = nil
                clearAccounts()
            }
            try await signIn(host: "localhost:\(number)", root: root)
        } catch {
            report(name, "\(error)")
        }
    }

    private static func signIn(host: String, root: URL) async throws {
        let accounts = HostingAccountsModel.shared
        clearAccounts()
        func requests() -> String { (try? String(contentsOf: root.appendingPathComponent("requests.log"), encoding: .utf8)) ?? "" }
        func reason(_ work: () async throws -> Void) async -> String {
            do { try await work() } catch let error as AccountSignInError { return "\(error.reason)" } catch { return "\(error)" }
            return "none"
        }

        let (model, url) = try await probe("account-repo")
        defer { model.closeRepository() }
        // A user name in the address, as Azure DevOps writes it, and a saved login that must not be asked.
        _ = try await Git.run(["remote", "add", "origin", "https://someone@\(host)/contoso/app.git"], in: url)
        let other = root.appendingPathComponent("other-helper")
        _ = try await Git.run(["config", "credential.helper", "!echo asked >> '\(other.path)' #"], in: url)
        let hook = url.appendingPathComponent(".git/hooks/pre-push")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\nenv > '\(root.path)/hook-env'\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        func push() async throws { try await PushCommand.push(localBranch: "main", remote: "origin", remoteBranch: "main", in: url) }

        // Two accounts match: the background says nothing, a push asks once and remembers.
        try accounts.add(provider: .gitea, host: host, organization: "", username: "", token: "good-token")
        try accounts.add(provider: .gitea, host: host, organization: "", username: "work", token: "good-token")
        let quiet = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        var asked = 0
        AccountPrompts.testAnswer = { _ in asked += 1; return nil }
        let cancelled = await reason(push)
        AccountPrompts.testAnswer = { asked += 1; return $0.last }
        let pushed = await reason(push)
        _ = await reason(push)
        let asWork = requests().contains("POST /contoso/app.git/git-receive-pack work")
        report("several accounts: a push asks once and remembers", quiet == "severalAccounts" && cancelled.contains("Cancel")
            && pushed == "none" && asked == 2 && asWork ? nil : "\(quiet) \(cancelled) \(pushed) \(asked) \(asWork)")

        let env = (try? String(contentsOf: root.appendingPathComponent("hook-env"), encoding: .utf8)) ?? ""
        let log = CommandLog.shared.entries().map { "\($0)" }.joined()
        report("a token is not in the environment of a hook or the command log",
               env.contains(AccountCredentialHelper.flag) && !env.contains("good-token") && !log.contains("good-token") ? nil : "\(env.count)")
        report("git's saved credentials are not asked", FileManager.default.fileExists(atPath: other.path) ? "asked" : nil)

        // The account picked in the Clone sheet: nobody is asked, and the clone keeps it as Automatic could not tell.
        let picked = accounts.accounts[1], before = asked
        let ownClone = try await CloneCommand.clone(url: "https://\(host)/contoso/app.git", into: root, localName: "picked", account: picked)
        let kept = await AccountChoice.load(host: host, in: ownClone)
        report("a clone keeps the account it was picked from", kept == .account(picked.id) && asked == before ? nil : "\(String(describing: kept)) \(asked)")

        // Clone, submodules and LFS. The first account has no user name: the one in the address is used.
        try accounts.delete(accounts.accounts[1])
        let clone = try await CloneCommand.clone(url: "https://\(host)/contoso/app.git", into: root, localName: "clone")
        _ = try await Git.run(["push", "--quiet", "\(root.path)/contoso/lib.git", "main"], in: url)
        try await Submodules.add(url: "https://\(host)/contoso/lib.git", path: "lib", in: clone)
        _ = try await Git.run(["submodule", "deinit", "-f", "lib"], in: clone)
        try? FileManager.default.removeItem(at: clone.appendingPathComponent(".git/modules/lib"))
        try await Submodules.update(paths: [], in: clone)
        let heads = try await RemoteHeads.load(remote: "origin", in: clone)
        let hasSubmodule = FileManager.default.fileExists(atPath: clone.appendingPathComponent("lib/a.txt").path)
        report("clone, submodules and the check for new commits sign in", hasSubmodule && heads.count == 1 ? nil : "\(hasSubmodule) \(heads)")
        if (try? await Git.run(["lfs", "version"], in: clone)) != nil {
            _ = try await LFSCommand.locks(remote: "origin", in: clone)
            report("Git LFS signs in", requests().contains("/info/lfs/locks") ? nil : "no request")
        }

        // The choice was of an account that is gone, so the repository is back to the one that is left.
        let automatic = await reason { try await FetchCommand.fetch(remote: "origin", in: url) }
        report("a removed account sets the repository back to Automatic", automatic == "none" ? nil : automatic)

        HostingAccountsModel.testTokens?.lockItems()
        let background = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        let unlocked = await reason { try await FetchCommand.fetch(remote: "origin", in: url) }
        report("after an update only a command of the user opens the Keychain",
               background == "locked" && unlocked == "none" ? nil : "\(background) \(unlocked)")

        let account = accounts.accounts[0]
        try accounts.update(account, provider: .gitea, host: host, organization: "", username: "", newToken: "expired-token")
        let rejected = await reason(push)
        let isKept = try accounts.store.loadToken(for: account) == "expired-token"
        report("a rejected token stops the push, names the account and is kept",
               rejected == "rejected" && isKept && !FileManager.default.fileExists(atPath: other.path) ? nil : "\(rejected) \(isKept)")

        _ = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        let count = requests().count
        let paused = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        let silent = requests().count == count
        try accounts.update(account, provider: .gitea, host: host, organization: "", username: "", newToken: "good-token", expires: day(5))
        let resumed = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        report("background checks pause after a refusal until the token changes",
               paused == "rejected" && silent && resumed == "none" ? nil : "\(paused) \(silent) \(resumed)")

        let launcher = AccountPrompts.launcher
        _ = await reason { try await FetchCommand.fetch(remote: "origin", in: url) }
        let toasts = launcher?.active.toasts.filter { $0.title == "Access Token Expires Soon" && $0.message.hasSuffix("expires in 5 days.") } ?? []
        report("a fetch with a token that expires soon shows a message", toasts.count == 1 ? nil : "\(toasts.count)")
        for toast in toasts { launcher?.active.dismissToast(toast.id) }

        try accounts.delete(account)
        let missing = await reason { try await FetchCommand.fetch(remote: "origin", allowsPrompts: false, in: url) }
        // Now git's own helper is asked, which also proves the checks above could have seen it.
        let own = FileManager.default.fileExists(atPath: other.path)
        report("without an account git's saved credentials are asked and the error offers to add one",
               missing == "noAccount" && own ? nil : "\(missing) \(own)")
    }
}
