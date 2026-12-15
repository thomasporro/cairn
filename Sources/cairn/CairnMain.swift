import Foundation
import GitCore

@main
enum CairnMain {
    static func main() async {
        let executablePath = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
        let version = resolveVersion(executablePath: executablePath)

        switch CairnCLI.parse(arguments: CommandLine.arguments) {
        case .success(.help):
            print(CairnCLI.helpText(version: version))
            exit(0)

        case .success(.version):
            print(CairnCLI.versionText(version: version))
            exit(0)

        case .success(.open(let rawPath)):
            let resolved = CairnURL.resolveLocalPath(rawPath)
            guard FileManager.default.fileExists(atPath: resolved.path) else {
                writeStderr("cairn: path does not exist: \(resolved.path)\n")
                exit(1)
            }

            let target = await CairnURL.resolveRepositoryOrFolder(at: resolved)
            guard let deepLink = CairnURL.openURL(forPath: target.path) else {
                writeStderr("cairn: failed to construct URL for path: \(target.path)\n")
                exit(1)
            }

            let exitCode = launchCairn(url: deepLink, executablePath: executablePath)
            exit(exitCode)

        case .failure(let error):
            writeStderr("cairn: \(error.message)\n")
            exit(2)
        }
    }

    private static func resolveVersion(executablePath: String) -> String {
        guard let appBundle = CairnCLI.enclosingAppBundle(forExecutablePath: executablePath) else {
            return CairnCLI.defaultVersion
        }
        let plistURL = appBundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let shortVersion = plist["CFBundleShortVersionString"] as? String,
              !shortVersion.isEmpty else {
            return CairnCLI.defaultVersion
        }
        return shortVersion
    }

    private static func launchCairn(url: URL, executablePath: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let appBundle = CairnCLI.enclosingAppBundle(forExecutablePath: executablePath) {
            process.arguments = ["-a", appBundle.path, url.absoluteString]
        } else {
            process.arguments = [url.absoluteString]
        }
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            writeStderr("cairn: failed to launch Cairn: \(error.localizedDescription)\n")
            return 1
        }
    }

    private static func writeStderr(_ message: String) {
        if let data = message.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}
