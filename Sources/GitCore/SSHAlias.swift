import Foundation
import os

/// Names of servers that exist only in `~/.ssh/config`, such as `github-work` for a second GitHub account.
/// `GitHostingService` needs the real name to know the host.
public enum SSHAlias {
    private static let publicHosts: Set<String> = [
        "github.com", "ssh.github.com", "gitlab.com", "altssh.gitlab.com", "bitbucket.org", "ssh.bitbucket.org",
        "codeberg.org", "gitee.com", "git.sr.ht", "ssh.dev.azure.com", "vs-ssh.visualstudio.com",
    ]

    // shortcut: a change of ~/.ssh/config counts after a restart; compare its date if users miss it.
    private static let known = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    /// The server behind `host`, once `learn` has seen it.
    static func resolve(_ host: String) -> String {
        guard let name = known.withLock({ $0[host.lowercased()] }) else { return host }
        // A real name can lead to an address inside the network, where the website is not.
        let isNickname = !host.contains(".") && name.contains(".") && name.contains(where: \.isLetter)
        return publicHosts.contains(name) || isNickname ? name : host
    }

    /// Asks ssh for the servers of the SSH addresses in `urls`. It only reads its config, without a connection.
    public static func learn(_ urls: [String], config: String? = nil) async {
        for host in Set(urls.compactMap(host(of:))) where !publicHosts.contains(host) && known.withLock({ $0[host] }) == nil {
            let name = await hostName(of: host, config: config) ?? host
            known.withLock { $0[host] = name }
        }
    }

    /// nil when `url` does not use SSH, or for a name that is not safe to give to a command.
    static func host(of url: String) -> String? {
        guard let host = GitHostingService.sshHost(of: url)?.lowercased(), !host.hasPrefix("-"),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else { return nil }
        return host
    }

    private static func hostName(of host: String, config: String?) async -> String? {
        await withCheckedContinuation { continuation in
            Git.readOnOwnThread {
                let process = Process(), out = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                process.arguments = (config.map { ["-F", $0] } ?? []) + ["-G", "--", host]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = out
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                // A `Match exec` in the config can run any command.
                let timeout = DispatchWorkItem { process.terminate() }
                DispatchQueue(label: "SSHAlias.timeout").asyncAfter(deadline: .now() + 3, execute: timeout)
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                timeout.cancel()
                let line = text.split(separator: "\n").first { $0.hasPrefix("hostname ") }
                continuation.resume(returning: line.map { $0.dropFirst("hostname ".count).lowercased() })
            }
        }
    }
}
