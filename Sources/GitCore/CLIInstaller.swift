import Foundation

/// Installation state for the `cairn` command-line symlink in a target directory.
public enum CLIInstallStatus: Equatable, Sendable {
    case installed(symlinkURL: URL, targetURL: URL)
    case installedElsewhere(symlinkURL: URL, actualTarget: URL)
    case conflict(existingURL: URL)
    case notInstalled(expectedURL: URL)
}

public enum CLIInstallError: Error, LocalizedError, Equatable, Sendable {
    case missingBundledBinary(URL)
    case existingFileIsNotSymlink(URL)
    case permissionDenied(directory: URL, command: String)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingBundledBinary(let url):
            "Bundled cairn binary not found at \(url.path)."
        case .existingFileIsNotSymlink(let url):
            "\(url.path) already exists and is not a symbolic link."
        case .permissionDenied(let directory, _):
            "Permission denied writing to \(directory.path)."
        case .operationFailed(let message):
            message
        }
    }
}

/// Manages installing and uninstalling the `cairn` symlink pointing to the bundled binary inside `Cairn.app`.
public enum CLIInstaller {
    public static let binaryName = "cairn"

    /// Default candidate directories scanned for an existing `cairn` installation (read-only).
    public static func defaultSearchDirectories(homeDirectory: String = NSHomeDirectory()) -> [URL] {
        [
            URL(fileURLWithPath: homeDirectory, isDirectory: true).appendingPathComponent(".local/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
        ]
    }

    /// Locates the bundled `cairn` binary inside `Cairn.app/Contents/SharedSupport/cairn`
    /// (falling back to a sibling `cairn` next to `CairnMac` in dev builds).
    public static func bundledBinaryURL(forMainExecutable mainExecutableURL: URL?) -> URL? {
        guard let mainExecutableURL else { return nil }
        let macOSDir = mainExecutableURL.deletingLastPathComponent()
        let sharedSupport = macOSDir
            .deletingLastPathComponent()
            .appendingPathComponent("SharedSupport", isDirectory: true)
            .appendingPathComponent(binaryName)
        if FileManager.default.isExecutableFile(atPath: sharedSupport.path) {
            return sharedSupport.standardizedFileURL
        }
        // Avoid matching the GUI executable itself on case-insensitive APFS (`Cairn` vs `cairn`).
        guard mainExecutableURL.lastPathComponent.caseInsensitiveCompare(binaryName) != .orderedSame else {
            return nil
        }
        let sibling = macOSDir.appendingPathComponent(binaryName)
        guard FileManager.default.isExecutableFile(atPath: sibling.path) else { return nil }
        return sibling.standardizedFileURL
    }

    /// Inspects `directory/cairn` relative to `expectedTarget`.
    public static func status(
        in directory: URL,
        expectedTarget: URL,
        binaryName: String = CLIInstaller.binaryName
    ) -> CLIInstallStatus {
        let linkURL = directory.appendingPathComponent(binaryName).standardizedFileURL
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: linkURL.path) else {
            return .notInstalled(expectedURL: linkURL)
        }
        let fileType = attrs[.type] as? FileAttributeType
        guard fileType == .typeSymbolicLink else {
            return .conflict(existingURL: linkURL)
        }
        guard let rawDest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) else {
            return .conflict(existingURL: linkURL)
        }
        let resolvedDest: URL
        if rawDest.hasPrefix("/") {
            resolvedDest = URL(fileURLWithPath: rawDest).standardizedFileURL
        } else {
            resolvedDest = directory.appendingPathComponent(rawDest).standardizedFileURL
        }
        let normalizedExpected = expectedTarget.resolvingSymlinksInPath().standardizedFileURL
        let normalizedDest = resolvedDest.resolvingSymlinksInPath().standardizedFileURL
        if normalizedDest.path == normalizedExpected.path {
            return .installed(symlinkURL: linkURL, targetURL: normalizedDest)
        }
        return .installedElsewhere(symlinkURL: linkURL, actualTarget: resolvedDest)
    }

    /// Scans `directories` for an existing `cairn` symlink matching `expectedTarget` (or any `cairn` symlink if none matches).
    public static func detect(
        in directories: [URL],
        expectedTarget: URL,
        binaryName: String = CLIInstaller.binaryName
    ) -> CLIInstallStatus? {
        var fallback: CLIInstallStatus?
        for dir in directories {
            let st = status(in: dir, expectedTarget: expectedTarget, binaryName: binaryName)
            switch st {
            case .installed:
                return st
            case .installedElsewhere:
                if fallback == nil { fallback = st }
            case .conflict, .notInstalled:
                continue
            }
        }
        return fallback
    }

    /// Creates or updates a symlink at `directory/cairn` pointing to `binaryURL`.
    @discardableResult
    public static func install(
        binaryURL: URL,
        into directory: URL,
        binaryName: String = CLIInstaller.binaryName,
        overwriteExistingSymlink: Bool = true
    ) throws -> URL {
        let fm = FileManager.default
        let target = binaryURL.standardizedFileURL
        guard fm.fileExists(atPath: target.path) else {
            throw CLIInstallError.missingBundledBinary(target)
        }

        let dir = directory.standardizedFileURL
        let linkURL = dir.appendingPathComponent(binaryName)
        let manualCmd = manualInstallCommand(binaryURL: target, directory: dir, binaryName: binaryName)

        do {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        } catch {
            if isPermissionError(error) {
                throw CLIInstallError.permissionDenied(directory: dir, command: manualCmd)
            }
            throw CLIInstallError.operationFailed(error.localizedDescription)
        }

        if let attrs = try? fm.attributesOfItem(atPath: linkURL.path) {
            let fileType = attrs[.type] as? FileAttributeType
            guard fileType == .typeSymbolicLink else {
                throw CLIInstallError.existingFileIsNotSymlink(linkURL)
            }
            if overwriteExistingSymlink {
                do {
                    try fm.removeItem(at: linkURL)
                } catch {
                    if isPermissionError(error) {
                        throw CLIInstallError.permissionDenied(directory: dir, command: manualCmd)
                    }
                    throw CLIInstallError.operationFailed(error.localizedDescription)
                }
            }
        }

        do {
            try fm.createSymbolicLink(at: linkURL, withDestinationURL: target)
            return linkURL
        } catch {
            if isPermissionError(error) {
                throw CLIInstallError.permissionDenied(directory: dir, command: manualCmd)
            }
            throw CLIInstallError.operationFailed(error.localizedDescription)
        }
    }

    /// Removes the `cairn` symlink from `directory`. Refuses to delete non-symlink files.
    public static func uninstall(
        from directory: URL,
        binaryName: String = CLIInstaller.binaryName
    ) throws {
        let fm = FileManager.default
        let dir = directory.standardizedFileURL
        let linkURL = dir.appendingPathComponent(binaryName)
        guard let attrs = try? fm.attributesOfItem(atPath: linkURL.path) else {
            return
        }
        let fileType = attrs[.type] as? FileAttributeType
        guard fileType == .typeSymbolicLink else {
            throw CLIInstallError.existingFileIsNotSymlink(linkURL)
        }
        do {
            try fm.removeItem(at: linkURL)
        } catch {
            if isPermissionError(error) {
                let cmd = "sudo rm \(shellQuote(linkURL.path))"
                throw CLIInstallError.permissionDenied(directory: dir, command: cmd)
            }
            throw CLIInstallError.operationFailed(error.localizedDescription)
        }
    }

    public static func manualInstallCommand(
        binaryURL: URL,
        directory: URL,
        binaryName: String = CLIInstaller.binaryName
    ) -> String {
        let dest = directory.appendingPathComponent(binaryName).path
        return "sudo ln -sf \(shellQuote(binaryURL.path)) \(shellQuote(dest))"
    }

    private static func shellQuote(_ path: String) -> String {
        "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isPermissionError(underlying)
        }
        return false
    }
}
