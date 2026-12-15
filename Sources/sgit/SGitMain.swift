import Foundation
import GitCore

@main
enum SGitMain {
    static func main() async {
        let executablePath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
        let version = resolveVersion(executablePath: executablePath)

        switch SGitCLI.parse(arguments: CommandLine.arguments) {
        case .success(.help):
            print(SGitCLI.helpText(version: version))
            exit(0)

        case .success(.version):
            print(SGitCLI.versionText(version: version))
            exit(0)

        case .success(.open(let rawPath)):
            let resolved = SourceGitURL.resolveLocalPath(rawPath)
            guard FileManager.default.fileExists(atPath: resolved.path) else {
                writeStderr("sgit: path does not exist: \(resolved.path)\n")
                exit(1)
            }

            let target = await SourceGitURL.resolveRepositoryOrFolder(at: resolved)
            guard let deepLink = SourceGitURL.openURL(forPath: target.path) else {
                writeStderr("sgit: failed to construct URL for path: \(target.path)\n")
                exit(1)
            }

            let exitCode = launchSourceGit(url: deepLink, executablePath: executablePath)
            exit(exitCode)

        case .failure(let error):
            writeStderr("sgit: \(error.message)\n")
            exit(2)
        }
    }

    private static func resolveVersion(executablePath: String) -> String {
        guard let appBundle = SGitCLI.enclosingAppBundle(forExecutablePath: executablePath) else {
            return SGitCLI.defaultVersion
        }
        let plistURL = appBundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let shortVersion = plist["CFBundleShortVersionString"] as? String,
              !shortVersion.isEmpty else {
            return SGitCLI.defaultVersion
        }
        return shortVersion
    }

    private static func launchSourceGit(url: URL, executablePath: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let appBundle = SGitCLI.enclosingAppBundle(forExecutablePath: executablePath) {
            process.arguments = ["-a", appBundle.path, url.absoluteString]
        } else {
            process.arguments = [url.absoluteString]
        }
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            writeStderr("sgit: failed to launch SourceGit: \(error.localizedDescription)\n")
            return 1
        }
    }

    private static func writeStderr(_ message: String) {
        if let data = message.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}
