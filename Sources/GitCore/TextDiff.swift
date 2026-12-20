import Foundation

public enum TextDiffLineType: Hashable, Sendable {
    case none
    case normal
    case indicator
    case added
    case deleted
}

public struct TextDiffLine: Identifiable, Hashable, Sendable {
    public internal(set) var id: Int
    public let type: TextDiffLineType
    public let content: String
    /// Exact bytes of the line when `content` can't reproduce them (trailing CR, or not UTF-8).
    /// Patches built from the diff must use these or they corrupt the file.
    public let raw: Data?
    public let oldLineNumber: Int
    public let newLineNumber: Int
    public var noNewLineEndOfFile: Bool

    public var oldLineText: String { oldLineNumber == 0 ? "" : "\(oldLineNumber)" }
    public var newLineText: String { newLineNumber == 0 ? "" : "\(newLineNumber)" }

    public var gutterSymbol: String {
        switch type {
        case .added: "+"
        case .deleted: "-"
        case .normal: " "
        case .indicator, .none: ""
        }
    }

    public init(
        id: Int = 0,
        type: TextDiffLineType = .none,
        content: String = "",
        raw: Data? = nil,
        oldLineNumber: Int = 0,
        newLineNumber: Int = 0,
        noNewLineEndOfFile: Bool = false
    ) {
        self.id = id
        self.type = type
        self.content = content
        self.raw = raw
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.noNewLineEndOfFile = noNewLineEndOfFile
    }
}

public struct SideBySideRow: Identifiable, Hashable, Sendable {
    public let id: Int
    public let old: TextDiffLine?
    public let new: TextDiffLine?

    public init(id: Int, old: TextDiffLine?, new: TextDiffLine?) {
        self.id = id
        self.old = old
        self.new = new
    }
}

public struct TextDiff: Hashable, Sendable {
    public var lines: [TextDiffLine] = []
    public var maxLineNumber: Int = 0
    public var addedLines: Int = 0
    public var deletedLines: Int = 0
    public var oldMode: Int = 0
    public var newMode: Int = 0
    public var oldHash: String = ""
    public var newHash: String = ""

    /// Pairs deleted/added lines into aligned side-by-side rows (mirrors TwoSideTextDiff).
    public func sideBySideRows() -> [SideBySideRow] {
        var oldCol: [TextDiffLine?] = []
        var newCol: [TextDiffLine?] = []

        func padColumns() {
            while oldCol.count < newCol.count { oldCol.append(nil) }
            while newCol.count < oldCol.count { newCol.append(nil) }
        }

        for line in lines {
            switch line.type {
            case .added:
                newCol.append(line)
            case .deleted:
                oldCol.append(line)
            case .indicator, .normal, .none:
                padColumns()
                oldCol.append(line)
                newCol.append(line)
            }
        }
        padColumns()

        return (0..<oldCol.count).map { i in
            SideBySideRow(id: i, old: oldCol[i], new: newCol[i])
        }
    }
}

public struct BinaryDiffInfo: Hashable, Sendable {
    public let oldSize: Int64
    public let newSize: Int64

    public init(oldSize: Int64, newSize: Int64) {
        self.oldSize = oldSize
        self.newSize = newSize
    }
}

/// Parsed Git LFS pointer diff (mirrors SourceGit `Models/DiffResult.cs` & `Commands/Diff.cs`).
public struct LFSDiff: Hashable, Sendable {
    public var oldOid: String
    public var oldSize: Int64
    public var newOid: String
    public var newSize: Int64

    public var isValid: Bool {
        !oldOid.isEmpty || !newOid.isEmpty
    }

    public init(oldOid: String = "", oldSize: Int64 = 0, newOid: String = "", newSize: Int64 = 0) {
        self.oldOid = oldOid
        self.oldSize = oldSize
        self.newOid = newOid
        self.newSize = newSize
    }
}

public struct DiffResult: Hashable, Sendable {
    public var isBinary: Bool = false
    public var isSubmoduleChange: Bool = false
    public var isTooLarge: Bool = false
    public var oldHash: String = ""
    public var newHash: String = ""
    public var oldMode: Int = 0
    public var newMode: Int = 0
    public var textDiff: TextDiff?
    public var binaryInfo: BinaryDiffInfo?
    public var lfsDiff: LFSDiff?

    public init(
        isBinary: Bool = false,
        isSubmoduleChange: Bool = false,
        isTooLarge: Bool = false,
        oldHash: String = "",
        newHash: String = "",
        oldMode: Int = 0,
        newMode: Int = 0,
        textDiff: TextDiff? = nil,
        binaryInfo: BinaryDiffInfo? = nil,
        lfsDiff: LFSDiff? = nil
    ) {
        self.isBinary = isBinary
        self.isSubmoduleChange = isSubmoduleChange
        self.isTooLarge = isTooLarge
        self.oldHash = oldHash
        self.newHash = newHash
        self.oldMode = oldMode
        self.newMode = newMode
        self.textDiff = textDiff
        self.binaryInfo = binaryInfo
        self.lfsDiff = lfsDiff
    }
}

public enum DiffTarget: Hashable, Sendable {
    case local(LocalChange, isStaged: Bool)
    case commit(Commit, FileChange)
    case revisions(base: String, target: String, file: FileChange)
    /// Two versions of one file diffed blob to blob, `<base>:<originalPath>` and `<target>:<path>`,
    /// so a file that was renamed still shows one diff (C# `DiffOption(FileVersion)` in File History).
    case fileVersions(base: String, target: String, file: FileChange)
    /// A file saved by Recover Lost Work next to the same file on disk now.
    case recovery(RecoveryDiffSource)

    public var path: String {
        switch self {
        case .local(let change, _): change.path
        case .commit(_, let file): file.path
        case .revisions(_, _, let file), .fileVersions(_, _, let file): file.path
        case .recovery(let source): source.path
        }
    }

    public var originalPath: String {
        switch self {
        case .local(let change, _): change.originalPath
        case .commit(_, let file): file.originalPath
        case .revisions(_, _, let file), .fileVersions(_, _, let file): file.originalPath
        case .recovery: ""
        }
    }

    public var isRecovery: Bool {
        if case .recovery = self { return true }
        return false
    }

    public var title: String {
        if originalPath.isEmpty || originalPath == "/dev/null" {
            return path
        }
        return "\(originalPath) → \(path)"
    }
}

/// `git diff` command & parser, mirrors src/Commands/Diff.cs and src/Models/DiffOption.cs.
public enum TextDiffCommand {
    public static let emptyTreeSHA1 = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    public static let emptyTreeSHA256 = "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321"
    /// The empty tree in the hash format of `sha`.
    public static func emptyTree(for sha: String) -> String {
        sha.count == 40 ? emptyTreeSHA1 : emptyTreeSHA256
    }

    public static let defaultMaxBytes = 2 * 1024 * 1024

    public static func args(
        for target: DiffTarget,
        contextLines: Int = DiffContext.minimum,
        ignoreWhitespace: Bool = false,
        ignoreCRAtEOL: Bool = false
    ) -> [String] {
        var result = ["diff", "--no-color", "--no-ext-diff", "--full-index", "--patch"]
        if ignoreWhitespace {
            result += ["--ignore-space-change", "--ignore-blank-lines"]
        }
        if ignoreCRAtEOL {
            result.append("--ignore-cr-at-eol")
        }
        result.append("--unified=\(contextLines)")

        switch target {
        case .local(let change, let isStaged):
            if !isStaged {
                if change.workTree == .added || change.workTree == .untracked {
                    result += ["--no-index", "--", "/dev/null", change.path]
                } else {
                    result.append("--")
                    if !change.originalPath.isEmpty {
                        result.append(change.originalPath)
                    }
                    result.append(change.path)
                }
            } else {
                result.append("--cached")
                if let parent = change.amendParent { result.append(parent) }
                result.append("--")
                if !change.originalPath.isEmpty {
                    result.append(change.originalPath)
                }
                result.append(change.path)
            }

        case .commit(let commit, let file):
            let base = commit.parents.first ?? emptyTree(for: commit.sha)
            result += [base, commit.sha, "--"]
            if !file.originalPath.isEmpty {
                result.append(file.originalPath)
            }
            result.append(file.path)

        case .revisions(let base, let target, let file):
            result += CompareRevisions.revisionArgs(start: base, end: target) + ["--"]
            if !file.originalPath.isEmpty {
                result.append(file.originalPath)
            }
            result.append(file.path)

        case .fileVersions(let base, let target, let file):
            // Blobs, so no pathspec (C# `_ignorePaths`).
            let oldPath = file.originalPath.isEmpty ? file.path : file.originalPath
            result += ["\(base):\(oldPath)", "\(target):\(file.path)"]

        case .recovery:
            // Loaded by `RecoveryStore.loadDiff` from the store, not the repository.
            break
        }

        return result
    }

    public static func parse(_ output: String, maxBytes: Int? = defaultMaxBytes) -> DiffResult {
        parse(Data(output.utf8), maxBytes: maxBytes)
    }

    public static func parse(_ output: Data, maxBytes: Int? = defaultMaxBytes) -> DiffResult {
        if let maxBytes, output.count > maxBytes {
            // Still check headers for binary files before declaring too large.
            let head = String(decoding: output.prefix(4096), as: UTF8.self)
            return head.gitLines().contains { $0.hasPrefix("Binary files ") }
                ? DiffResult(isBinary: true)
                : DiffResult(isTooLarge: true)
        }

        var result = DiffResult()
        var textDiff = TextDiff()
        var deletedBuffer: [TextDiffLine] = []
        var addedBuffer: [TextDiffLine] = []
        var oldLine = 0
        var newLine = 0
        var isInChunk = false
        var nextID = 0

        enum LastTarget {
            case main(Int)
            case deleted(Int)
            case added(Int)
        }
        var lastTarget: LastTarget?

        func flushBuffers() {
            for var line in deletedBuffer + addedBuffer {
                line.id = nextID
                nextID += 1
                textDiff.lines.append(line)
            }
            deletedBuffer.removeAll(keepingCapacity: true)
            addedBuffer.removeAll(keepingCapacity: true)
            lastTarget = nil
        }

        for rawLine in [UInt8](output).split(separator: 0x0A) {
            let trimmed = rawLine.last == 0x0D ? rawLine.dropLast() : rawLine
            guard let prefix = trimmed.first else { continue }

            if isInChunk {
                let text = trimmed.dropFirst()
                let valid = String(validating: text, as: UTF8.self)
                let content = valid ?? String(decoding: text, as: UTF8.self)
                let raw = valid == nil || trimmed.count != rawLine.count ? Data(rawLine.dropFirst()) : nil
                if prefix == UInt8(ascii: "-") {
                    textDiff.deletedLines += 1
                    deletedBuffer.append(TextDiffLine(
                        id: 0,
                        type: .deleted,
                        content: content,
                        raw: raw,
                        oldLineNumber: oldLine,
                        newLineNumber: 0
                    ))
                    lastTarget = .deleted(deletedBuffer.count - 1)
                    oldLine += 1
                    continue
                }
                if prefix == UInt8(ascii: "+") {
                    textDiff.addedLines += 1
                    addedBuffer.append(TextDiffLine(
                        id: 0,
                        type: .added,
                        content: content,
                        raw: raw,
                        oldLineNumber: 0,
                        newLineNumber: newLine
                    ))
                    lastTarget = .added(addedBuffer.count - 1)
                    newLine += 1
                    continue
                }
                if prefix == UInt8(ascii: " ") {
                    flushBuffers()
                    textDiff.lines.append(TextDiffLine(
                        id: nextID,
                        type: .normal,
                        content: content,
                        raw: raw,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine
                    ))
                    lastTarget = .main(textDiff.lines.count - 1)
                    nextID += 1
                    oldLine += 1
                    newLine += 1
                    continue
                }
                if prefix == UInt8(ascii: "\\") {
                    if content == " No newline at end of file" {
                        switch lastTarget {
                        case .main(let i):
                            textDiff.lines[i].noNewLineEndOfFile = true
                        case .deleted(let i):
                            deletedBuffer[i].noNewLineEndOfFile = true
                        case .added(let i):
                            addedBuffer[i].noNewLineEndOfFile = true
                        case nil:
                            break
                        }
                    }
                    continue
                }

                flushBuffers()
                isInChunk = false
            }

            let line = String(decoding: trimmed, as: UTF8.self)
            if let (startOld, startNew) = parseHunkHeader(line) {
                oldLine = startOld
                newLine = startNew
                textDiff.lines.append(TextDiffLine(
                    id: nextID,
                    type: .indicator,
                    content: line,
                    oldLineNumber: 0,
                    newLineNumber: 0
                ))
                lastTarget = .main(textDiff.lines.count - 1)
                nextID += 1
                isInChunk = true
                continue
            }

            parseHeaderLine(line, into: &result)
            if result.isBinary {
                break
            }
        }

        if isInChunk {
            flushBuffers()
        }

        if result.isBinary || textDiff.lines.isEmpty {
            result.textDiff = nil
            return result
        }

        if textDiff.lines.count < 4 && textDiff.lines.count > 1 {
            let isSubmodule = textDiff.lines.dropFirst().allSatisfy {
                $0.content.hasPrefix("Subproject commit ")
            }
            if isSubmodule {
                result.isSubmoduleChange = true
                result.textDiff = nil
                return result
            }
        }

        // Mirror SourceGit `Commands/Diff.cs`: detect Git LFS pointer diffs.
        if let lfs = parseLFSPointerDiff(lines: textDiff.lines) {
            result.lfsDiff = lfs
            result.textDiff = nil
            return result
        }

        textDiff.maxLineNumber = max(oldLine, newLine)
        textDiff.oldMode = result.oldMode
        textDiff.newMode = result.newMode
        textDiff.oldHash = result.oldHash
        textDiff.newHash = result.newHash
        result.textDiff = textDiff
        return result
    }

    private static let immutableCache = AsyncLRUCache<String, DiffResult>(capacity: 64)

    public static func clearCache() async {
        await immutableCache.removeAll()
    }

    static func isImmutableHexSHA(_ ref: String) -> Bool {
        guard ref.count == 40 || ref.count == 64 else { return false }
        return ref.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66) || (b >= 0x41 && b <= 0x46)
        }
    }

    private static func parseLFSPointerDiff(lines: [TextDiffLine]) -> LFSDiff? {
        let contentLines = lines.filter { $0.type != .indicator && $0.type != .none }
        guard let first = contentLines.first,
              first.content.hasPrefix("version https://git-lfs.github.com/spec/") else {
            return nil
        }
        // Moving a file out of LFS leaves its real content on the new side: that is a text diff.
        let pointerKeys = ["version ", "oid ", "size ", "ext-"]
        guard contentLines.allSatisfy({ line in pointerKeys.contains { line.content.hasPrefix($0) } }) else { return nil }
        var lfs = LFSDiff()
        for line in contentLines {
            if line.content.hasPrefix("oid sha256:") {
                let oid = String(line.content.dropFirst("oid sha256:".count))
                switch line.type {
                case .deleted:
                    lfs.oldOid = oid
                case .added:
                    lfs.newOid = oid
                case .normal:
                    lfs.oldOid = oid
                    lfs.newOid = oid
                case .indicator, .none:
                    break
                }
            } else if line.content.hasPrefix("size ") {
                let size = Int64(line.content.dropFirst("size ".count).trimmingCharacters(in: .whitespaces)) ?? 0
                switch line.type {
                case .deleted:
                    lfs.oldSize = size
                case .added:
                    lfs.newSize = size
                case .normal:
                    lfs.oldSize = size
                    lfs.newSize = size
                case .indicator, .none:
                    break
                }
            }
        }
        return lfs.isValid ? lfs : nil
    }

    private static func cacheKey(
        for target: DiffTarget,
        in repo: URL,
        contextLines: Int,
        ignoreWhitespace: Bool,
        ignoreCRAtEOL: Bool,
        allowLarge: Bool
    ) -> String? {
        switch target {
        case .local:
            return nil
        case .commit(let commit, let file):
            return "\(repo.path)|commit|\(commit.sha)|\(file.originalPath)|\(file.path)|\(contextLines)|\(ignoreWhitespace)|\(ignoreCRAtEOL)|\(allowLarge)"
        case .revisions(let base, let end, let file):
            guard isImmutableHexSHA(base) && isImmutableHexSHA(end) else { return nil }
            return "\(repo.path)|rev|\(base)|\(end)|\(file.originalPath)|\(file.path)|\(contextLines)|\(ignoreWhitespace)|\(ignoreCRAtEOL)|\(allowLarge)"
        case .fileVersions(let base, let end, let file):
            guard isImmutableHexSHA(base) && isImmutableHexSHA(end) else { return nil }
            return "\(repo.path)|blobs|\(base)|\(end)|\(file.originalPath)|\(file.path)|\(contextLines)|\(ignoreWhitespace)|\(ignoreCRAtEOL)|\(allowLarge)"
        case .recovery:
            // The file on disk can change.
            return nil
        }
    }

    public static func load(
        for target: DiffTarget,
        in repo: URL,
        contextLines: Int = DiffContext.minimum,
        ignoreWhitespace: Bool = false,
        ignoreCRAtEOL: Bool = false,
        allowLarge: Bool = false
    ) async -> DiffResult {
        if case .recovery(let source) = target {
            return await RecoveryStore.loadDiff(source, contextLines: contextLines, ignoreWhitespace: ignoreWhitespace, allowLarge: allowLarge)
        }
        let key = cacheKey(
            for: target,
            in: repo,
            contextLines: contextLines,
            ignoreWhitespace: ignoreWhitespace,
            ignoreCRAtEOL: ignoreCRAtEOL,
            allowLarge: allowLarge
        )
        if let key, let cached = await immutableCache.get(key) {
            return cached
        }

        let cmdArgs = args(
            for: target,
            contextLines: contextLines,
            ignoreWhitespace: ignoreWhitespace,
            ignoreCRAtEOL: ignoreCRAtEOL
        )
        guard let output = try? await Git.runCapture([Staging.literal] + cmdArgs, in: repo) else {
            return DiffResult()
        }
        guard !Task.isCancelled else { return DiffResult() }

        let maxBytes: Int? = allowLarge ? nil : defaultMaxBytes
        var result = await Task.detached(priority: .userInitiated) {
            var parsed = parse(output.stdoutData, maxBytes: maxBytes)
            parsed.textDiff = parsed.textDiff?.separatingHunks(contextLines: contextLines)
            return parsed
        }.value
        guard !Task.isCancelled else { return DiffResult() }

        if result.isBinary {
            let sizes = await queryBinarySizes(for: target, in: repo)
            result.binaryInfo = sizes
        }
        if let key, output.exitCode <= 1, !Task.isCancelled {
            await immutableCache.set(key, value: result)
        }
        return result
    }

    private static func queryBinarySizes(for target: DiffTarget, in repo: URL) async -> BinaryDiffInfo {
        switch target {
        case .local(let change, let isStaged):
            let oldPath = change.originalPath.isEmpty ? change.path : change.originalPath
            if !isStaged {
                let oldSize: Int64
                if change.workTree == .untracked || change.workTree == .added {
                    oldSize = 0
                } else {
                    oldSize = await objectSize(spec: ":\(oldPath)", in: repo)
                }
                let newSize = fileSizeOnDisk(path: change.path, in: repo)
                return BinaryDiffInfo(oldSize: oldSize, newSize: newSize)
            } else {
                let oldSize = await objectSize(spec: "\(change.amendParent ?? "HEAD"):\(oldPath)", in: repo)
                let newSize = await objectSize(spec: ":\(change.path)", in: repo)
                return BinaryDiffInfo(oldSize: oldSize, newSize: newSize)
            }

        case .commit(let commit, let file):
            let oldPath = file.originalPath.isEmpty ? file.path : file.originalPath
            let oldSize: Int64
            if let parent = commit.parents.first {
                oldSize = await objectSize(spec: "\(parent):\(oldPath)", in: repo)
            } else {
                oldSize = 0
            }
            let newSize = await objectSize(spec: "\(commit.sha):\(file.path)", in: repo)
            return BinaryDiffInfo(oldSize: oldSize, newSize: newSize)

        case .revisions(let base, let target, let file), .fileVersions(let base, let target, let file):
            let oldPath = file.originalPath.isEmpty ? file.path : file.originalPath
            let oldSize = await objectSize(spec: "\(base):\(oldPath)", in: repo)
            let newSize = await objectSize(spec: "\(target):\(file.path)", in: repo)
            return BinaryDiffInfo(oldSize: oldSize, newSize: newSize)

        case .recovery:
            return BinaryDiffInfo(oldSize: 0, newSize: 0)
        }
    }

    private static func objectSize(spec: String, in repo: URL) async -> Int64 {
        guard let out = try? await Git.run(["cat-file", "-s", spec], in: repo) else { return 0 }
        return Int64(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private static func fileSizeOnDisk(path: String, in repo: URL) -> Int64 {
        let fileURL = repo.appendingPathComponent(path)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }

    private static func parseHunkHeader(_ line: String) -> (Int, Int)? {
        guard line.hasPrefix("@@ -") else { return nil }
        // Format: @@ -oldStart(,oldCount)? +newStart(,newCount)? @@...
        let rest = line.dropFirst(4)
        guard let plusIdx = rest.firstIndex(of: "+") else { return nil }
        let oldPart = rest[..<plusIdx].trimmingCharacters(in: .whitespaces)
        let afterPlus = rest[rest.index(after: plusIdx)...]
        guard let endRange = afterPlus.range(of: " @@") else { return nil }
        let newPart = afterPlus[..<endRange.lowerBound].trimmingCharacters(in: .whitespaces)

        let oldStartStr = oldPart.split(separator: ",").first.map(String.init) ?? ""
        let newStartStr = newPart.split(separator: ",").first.map(String.init) ?? ""
        guard let oldStart = Int(oldStartStr), let newStart = Int(newStartStr) else { return nil }
        return (oldStart, newStart)
    }

    private static func parseHeaderLine(_ line: String, into result: inout DiffResult) {
        if line.hasPrefix("diff ") { return }
        if line.hasPrefix("old mode "), let v = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces)) {
            result.oldMode = v
            return
        }
        if line.hasPrefix("new mode "), let v = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces)) {
            result.newMode = v
            return
        }
        if line.hasPrefix("deleted file mode "), let v = Int(line.dropFirst(18).trimmingCharacters(in: .whitespaces)) {
            result.oldMode = v
            return
        }
        if line.hasPrefix("new file mode "), let v = Int(line.dropFirst(14).trimmingCharacters(in: .whitespaces)) {
            result.newMode = v
            return
        }
        if line.hasPrefix("index ") {
            let rest = line.dropFirst(6)
            let token = rest.split(separator: " ").first.map(String.init) ?? ""
            let parts = token.components(separatedBy: "..")
            if parts.count == 2 {
                if result.oldHash.isEmpty { result.oldHash = parts[0] }
                result.newHash = parts[1]
            }
            return
        }
        if line.hasPrefix("Binary files ") {
            result.isBinary = true
        }
    }
}
