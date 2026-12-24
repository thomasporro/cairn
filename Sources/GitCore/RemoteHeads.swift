import Foundation

/// Asks a remote where its branches are, without downloading anything or changing a ref.
public enum RemoteHeads {
    static func args(_ remote: String) -> [String] { ["ls-remote", "--heads", "--refs", remote] }

    /// Commit by remote-tracking ref (`refs/remotes/origin/main`), only for branches a fetch would update.
    /// Never opens a password dialog.
    public static func load(remote: String, in repo: URL) async throws -> [String: String] {
        let specs = try await Git.run(["config", "--get-all", "remote.\(remote).fetch"], in: repo)
        let output = try await RemoteCommand.signedIn(to: remote, allowsPrompts: false, in: repo) { env in
            try await Git.run(args(remote), in: repo, extraEnv: env)
        }
        return parse(output, refspecs: specs.gitLines().map(String.init))
    }

    static func parse(_ output: String, refspecs: [String]) -> [String: String] {
        var heads: [String: String] = [:]
        for line in output.gitLines() {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            if let ref = trackingRef(for: String(parts[1]), refspecs: refspecs) { heads[ref] = String(parts[0]) }
        }
        return heads
    }

    /// A clone can follow one branch or leave some out, so the refspecs decide what counts.
    static func trackingRef(for ref: String, refspecs: [String]) -> String? {
        if refspecs.contains(where: { $0.hasPrefix("^") && match(ref, String($0.dropFirst())) != nil }) { return nil }
        for spec in refspecs where !spec.hasPrefix("^") {
            let sides = spec.drop { $0 == "+" }.split(separator: ":").map(String.init)
            guard sides.count == 2, let matched = match(ref, sides[0]) else { continue }
            let target = sides[1].replacingOccurrences(of: "*", with: matched)
            if target.hasPrefix("refs/remotes/") { return target }
        }
        return nil
    }

    /// What `*` stands for, "" when the pattern has none, nil when it does not match.
    private static func match(_ ref: String, _ pattern: String) -> String? {
        guard let star = pattern.firstIndex(of: "*") else { return ref == pattern ? "" : nil }
        let prefix = pattern[..<star], suffix = pattern[pattern.index(after: star)...]
        guard ref.count >= prefix.count + suffix.count, ref.hasPrefix(prefix), ref.hasSuffix(suffix) else { return nil }
        return String(ref.dropFirst(prefix.count).dropLast(suffix.count))
    }
}
