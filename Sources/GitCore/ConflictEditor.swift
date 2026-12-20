import Foundation

public enum ConflictResolution: Hashable, Sendable {
    case mine
    case theirs
    case bothMineFirst
    case bothTheirsFirst
    /// Single lines, as offsets into each side. Made by `ConflictDocument.toggling`, which never leaves both empty.
    case lines(mine: Set<Int>, theirs: Set<Int>, theirsFirst: Bool)

    var sides: [ConflictSide] {
        switch self {
        case .mine: [.mine]
        case .theirs: [.theirs]
        case .bothMineFirst, .lines(_, _, theirsFirst: false): [.mine, .theirs]
        case .bothTheirsFirst, .lines(_, _, theirsFirst: true): [.theirs, .mine]
        }
    }

    /// The same lines with the other side first.
    public var swapped: ConflictResolution {
        switch self {
        case .mine, .theirs: self
        case .bothMineFirst: .bothTheirsFirst
        case .bothTheirsFirst: .bothMineFirst
        case .lines(let mine, let theirs, let theirsFirst): .lines(mine: mine, theirs: theirs, theirsFirst: !theirsFirst)
        }
    }
}

public enum ConflictEditorError: Error, LocalizedError, Equatable {
    case notAFile
    case binary
    case brokenMarkers(line: Int)
    case ambiguousSeparator(line: Int)
    case unresolved(Int)
    case changedOnDisk

    public var errorDescription: String? {
        switch self {
        case .notAFile:
            "There is no regular file at this path."
        case .binary:
            "Binary files can’t be resolved line by line."
        case .brokenMarkers(let line):
            "The conflict markers at line \(line) are incomplete. Fix them in a text editor or use a merge tool."
        case .ambiguousSeparator(let line):
            "The conflict at line \(line) contains another ======= line, so Mine and Theirs can’t be told apart. Use a text editor or a merge tool."
        case .unresolved(let count):
            "Resolve \(count == 1 ? "the last conflict" : "the \(count) conflicts left") before saving."
        case .changedOnDisk:
            "The file changed on disk. Reload it to resolve the new version."
        }
    }
}

/// A file with conflict markers, kept as raw bytes: C# decodes it to a string, which damages text
/// that is not UTF-8 and drops a byte order mark.
public struct ConflictDocument: Equatable, Sendable {
    public struct Region: Equatable, Sendable {
        /// Lines of the whole block, markers included.
        let lines: Range<Int>
        let mine: Range<Int>
        let theirs: Range<Int>

        func range(_ side: ConflictSide) -> Range<Int> { side == .mine ? mine : theirs }
    }

    static let defaultMarkerSize = 7

    let bytes: [UInt8]
    /// Byte range of each line, terminator included.
    let lines: [Range<Int>]
    public let regions: [Region]
    /// Sides whose own version of the file does not end with a newline. Git adds one before a marker.
    let sidesWithoutFinalNewline: Set<ConflictSide>
    private let isUTF8: Bool
    private let hasMixedLineEndings: Bool

    init(
        _ data: Data,
        markerSize: Int = Self.defaultMarkerSize,
        sidesWithoutFinalNewline: Set<ConflictSide> = []
    ) throws {
        let bytes = [UInt8](data)
        guard !bytes.contains(0) else { throw ConflictEditorError.binary }
        var lines: [Range<Int>] = []
        var start = 0
        for (i, byte) in bytes.enumerated() where byte == 0x0A {
            lines.append(start..<(i + 1))
            start = i + 1
        }
        if start < bytes.count { lines.append(start..<bytes.count) }

        self.bytes = bytes
        self.lines = lines
        self.sidesWithoutFinalNewline = sidesWithoutFinalNewline
        isUTF8 = String(validating: bytes, as: UTF8.self) != nil
        let crlfCount = lines.count { Self.contentEnd(of: $0, in: bytes) == $0.upperBound - 2 }
        let lfCount = lines.count { bytes[$0.upperBound - 1] == 0x0A } - crlfCount
        hasMixedLineEndings = crlfCount > 0 && lfCount > 0
        regions = try Self.parse(lines, bytes: bytes, size: markerSize)
    }

    private static func contentEnd(of line: Range<Int>, in bytes: [UInt8]) -> Int {
        guard !line.isEmpty, bytes[line.upperBound - 1] == 0x0A else { return line.upperBound }
        let end = line.upperBound - 1
        return end > line.lowerBound && bytes[end - 1] == 0x0D ? end - 1 : end
    }

    private static func parse(_ lines: [Range<Int>], bytes: [UInt8], size: Int) throws -> [Region] {
        /// Exactly `size` marker characters, alone or before a label: nested conflicts use longer markers.
        func isMarker(_ line: Int, _ character: Character) -> Bool {
            let content = lines[line].lowerBound..<contentEnd(of: lines[line], in: bytes)
            guard content.count >= size else { return false }
            let end = content.lowerBound + size
            guard bytes[content.lowerBound..<end].allSatisfy({ $0 == character.asciiValue }) else { return false }
            return end == content.upperBound || (character != "=" && bytes[end] == UInt8(ascii: " "))
        }

        var regions: [Region] = []
        var i = 0
        while i < lines.count {
            guard isMarker(i, "<") else {
                if isMarker(i, ">") { throw ConflictEditorError.brokenMarkers(line: i + 1) }
                i += 1
                continue
            }
            let start = i
            var base: Int?
            var separator: Int?
            i += 1
            while i < lines.count, !isMarker(i, ">") {
                if isMarker(i, "<") { throw ConflictEditorError.brokenMarkers(line: start + 1) }
                if isMarker(i, "=") {
                    guard separator == nil else { throw ConflictEditorError.ambiguousSeparator(line: start + 1) }
                    separator = i
                } else if base == nil, separator == nil, isMarker(i, "|") {
                    base = i
                }
                i += 1
            }
            guard i < lines.count, let separator else { throw ConflictEditorError.brokenMarkers(line: start + 1) }
            regions.append(Region(
                lines: start..<(i + 1),
                mine: (start + 1)..<(base ?? separator),
                theirs: (separator + 1)..<i
            ))
            i += 1
        }
        return regions
    }

    /// Lines of the file that `resolution` takes from one side, in order.
    private func picked(_ side: ConflictSide, of region: Region, by resolution: ConflictResolution) -> [Int] {
        let range = region.range(side)
        guard case .lines(let mine, let theirs, _) = resolution else {
            return resolution.sides.contains(side) ? Array(range) : []
        }
        let offsets = side == .mine ? mine : theirs
        return range.filter { offsets.contains($0 - range.lowerBound) }
    }

    /// Adds or removes one line of a side. Nil, so unresolved, once no line is left: dropping both sides by
    /// unticking the last line would be too easy to miss.
    public func toggling(
        _ offset: Int, of side: ConflictSide, in conflict: Int, from resolution: ConflictResolution?
    ) -> ConflictResolution? {
        let region = regions[conflict]
        func offsets(_ side: ConflictSide) -> Set<Int> {
            guard let resolution else { return [] }
            return Set(picked(side, of: region, by: resolution).map { $0 - region.range(side).lowerBound })
        }
        var mine = offsets(.mine), theirs = offsets(.theirs)
        if side == .mine { mine.formSymmetricDifference([offset]) } else { theirs.formSymmetricDifference([offset]) }
        let theirsFirst = resolution?.sides == [.theirs, .mine]
        // A whole side gets its own name, so its button shows as chosen.
        return switch (mine.count, theirs.count) {
        case (0, 0): nil
        case (region.mine.count, 0): .mine
        case (0, region.theirs.count): .theirs
        case (region.mine.count, region.theirs.count): theirsFirst ? .bothTheirsFirst : .bothMineFirst
        default: .lines(mine: mine, theirs: theirs, theirsFirst: theirsFirst)
        }
    }

    /// How many lines the resolution takes from a side.
    public func pickedCount(of side: ConflictSide, in conflict: Int, by resolution: ConflictResolution) -> Int {
        picked(side, of: regions[conflict], by: resolution).count
    }

    /// The file with every conflict replaced by its resolution, byte for byte.
    public func merged(_ resolutions: [ConflictResolution?]) throws -> Data {
        let unresolved = regions.count - resolutions.compactMap(\.self).count
        guard unresolved == 0, resolutions.count == regions.count else {
            throw ConflictEditorError.unresolved(max(unresolved, 1))
        }
        var output = Data(capacity: bytes.count)
        func append(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            output.append(contentsOf: bytes[lines[range.lowerBound].lowerBound..<lines[range.upperBound - 1].upperBound])
        }
        var next = 0
        for (region, resolution) in zip(regions, resolutions) {
            append(next..<region.lines.lowerBound)
            let picks = resolution.map { resolution in
                resolution.sides.flatMap { side in picked(side, of: region, by: resolution).map { (side: side, line: $0) } }
            } ?? []
            for pick in picks { append(pick.line..<(pick.line + 1)) }
            next = region.lines.upperBound
            // Only the side's own last line lacks a newline, not any line that happens to end up last.
            if next == lines.count, let last = picks.last, last.line == region.range(last.side).upperBound - 1,
               sidesWithoutFinalNewline.contains(last.side) {
                output.removeLast()
                if output.last == 0x0D { output.removeLast() }
            }
        }
        append(next..<lines.count)
        return output
    }

    /// Text of a line for display only; it never goes back into the file.
    func text(_ line: Int) -> String {
        let range = lines[line]
        let end = Self.contentEnd(of: range, in: bytes)
        let content = bytes[range.lowerBound..<end]
        let text = isUTF8
            ? String(decoding: content, as: UTF8.self)
            : String(bytes: content, encoding: .isoLatin1) ?? String(decoding: content, as: UTF8.self)
        // Otherwise two lines that differ only in their ending look the same.
        return hasMixedLineEndings && end + 2 == range.upperBound ? text + "␍" : text
    }
}

/// One row of the editor. The three panes always have the same number of rows, so they scroll as one.
public struct ConflictRow: Identifiable, Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public let number: Int
        public let text: String
        /// nil for a line outside the conflicts.
        public let side: ConflictSide?
        /// Place of the line in its side of the conflict.
        public var offset = 0
        /// Whether the result takes this line.
        public var isPicked = false
    }

    public let id: Int
    /// Index of the conflict this row belongs to.
    public let conflict: Int?
    /// The row with the buttons, above the lines of a conflict.
    public let isHeader: Bool
    public let mine: Cell?
    public let theirs: Cell?
    public let result: Cell?
}

extension ConflictDocument {
    public func lineCount(of side: ConflictSide, in conflict: Int) -> Int { regions[conflict].range(side).count }

    public func rows(_ resolutions: [ConflictResolution?]) -> [ConflictRow] {
        var rows: [ConflictRow] = []
        rows.reserveCapacity(lines.count)
        var mineNumber = 0, theirsNumber = 0, resultNumber = 0

        func appendCommon(_ range: Range<Int>) {
            for line in range {
                let text = text(line)
                mineNumber += 1
                theirsNumber += 1
                resultNumber += 1
                rows.append(ConflictRow(
                    id: rows.count, conflict: nil, isHeader: false,
                    mine: .init(number: mineNumber, text: text, side: nil),
                    theirs: .init(number: theirsNumber, text: text, side: nil),
                    result: .init(number: resultNumber, text: text, side: nil)
                ))
            }
        }
        func cells(
            _ side: ConflictSide, _ region: Region, _ resolution: ConflictResolution?, number: inout Int
        ) -> [ConflictRow.Cell] {
            let range = region.range(side)
            let picks = Set(resolution.map { picked(side, of: region, by: $0) } ?? [])
            return range.map { line in
                number += 1
                return .init(
                    number: number, text: text(line), side: side,
                    offset: line - range.lowerBound, isPicked: picks.contains(line)
                )
            }
        }

        var next = 0
        for (index, region) in regions.enumerated() {
            appendCommon(next..<region.lines.lowerBound)
            rows.append(ConflictRow(id: rows.count, conflict: index, isHeader: true, mine: nil, theirs: nil, result: nil))
            let resolution = resolutions[index]
            let mine = cells(.mine, region, resolution, number: &mineNumber)
            let theirs = cells(.theirs, region, resolution, number: &theirsNumber)
            let picks = (resolution?.sides ?? []).flatMap { ($0 == .mine ? mine : theirs).filter(\.isPicked) }
            let result = picks.map { cell in
                resultNumber += 1
                return ConflictRow.Cell(number: resultNumber, text: cell.text, side: cell.side)
            }
            for i in 0..<max(mine.count, theirs.count, result.count) {
                rows.append(ConflictRow(
                    id: rows.count, conflict: index, isHeader: false,
                    mine: i < mine.count ? mine[i] : nil,
                    theirs: i < theirs.count ? theirs[i] : nil,
                    result: i < result.count ? result[i] : nil
                ))
            }
            next = region.lines.upperBound
        }
        appendCommon(next..<lines.count)
        return rows
    }
}

/// Loads a conflicted file and writes the resolved one, mirrors `MergeConflictEditor.cs`.
public enum ConflictEditor {
    public static func load(_ path: String, in repo: URL) async throws -> ConflictDocument {
        let data = try read(path, in: repo)
        var withoutNewline: Set<ConflictSide> = []
        for (side, stage) in [(ConflictSide.mine, 2), (.theirs, 3)] {
            let blob = try await Git.runCapture(["cat-file", "blob", ":\(stage):\(path)"], in: repo)
            if blob.exitCode == 0, let last = blob.stdoutData.last, last != 0x0A { withoutNewline.insert(side) }
        }
        return try ConflictDocument(
            data,
            markerSize: await markerSize(path, in: repo),
            sidesWithoutFinalNewline: withoutNewline
        )
    }

    /// Whether the file still has the bytes `document` was read from.
    public static func isCurrent(_ document: ConflictDocument, at path: String, in repo: URL) async -> Bool {
        (try? read(path, in: repo)).map { $0.elementsEqual(document.bytes) } ?? false
    }

    /// Writes the result and stages the file. Nothing is written when the file changed since `load`.
    public static func saveAndStage(
        _ document: ConflictDocument,
        resolutions: [ConflictResolution?],
        change: LocalChange,
        in repo: URL
    ) async throws {
        let output = try document.merged(resolutions)
        let current = try read(change.path, in: repo)
        // Already written by an earlier try that failed to stage.
        if current != output {
            guard current.elementsEqual(document.bytes) else { throw ConflictEditorError.changedOnDisk }
            try output.write(to: repo.appendingPathComponent(change.path), options: .atomic)
        }
        try await Staging.stage([change], in: repo)
    }

    private static func read(_ path: String, in repo: URL) throws -> Data {
        let url = repo.appendingPathComponent(path)
        // Following a symlink would edit a file that is not the one in conflict.
        guard let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType,
              type == .typeRegular else { throw ConflictEditorError.notAFile }
        return try Data(contentsOf: url)
    }

    private static func markerSize(_ path: String, in repo: URL) async throws -> Int {
        let out = try await Git.run(["check-attr", "-z", "conflict-marker-size", "--", path], in: repo)
        let value = out.split(separator: "\0").last.flatMap { Int($0) } ?? 0
        return value > 0 ? value : ConflictDocument.defaultMarkerSize
    }
}

/// What one side of a conflict is, in the words of `MergeConflictEditor.cs`.
public struct ConflictSideLabel: Equatable, Sendable {
    /// Branch, tag or short SHA; "Patch" or "Stash or Patch" when git has no commit for it.
    public let name: String
    public let subject: String

    public init(name: String, subject: String) {
        self.name = name
        self.subject = subject
    }
}

extension ConflictCommand {
    /// In a rebase, Mine is the branch being rebased onto and Theirs the commit being moved.
    public static func sideLabels(in repo: URL) async -> (mine: ConflictSideLabel, theirs: ConflictSideLabel) {
        let gitDir = InProgressCommand.resolveGitDir(in: repo)
        func stateFile(_ name: String) -> String? {
            let text = try? String(contentsOf: gitDir.appendingPathComponent(name), encoding: .utf8)
            return text?.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        let mine: String
        let theirs: String?
        var fallback = "Stash or Patch"
        switch InProgressCommand.detect(in: repo)?.operation {
        case .merge: (mine, theirs) = ("HEAD", stateFile("MERGE_HEAD"))
        case .cherryPick: (mine, theirs) = ("HEAD", stateFile("CHERRY_PICK_HEAD"))
        case .revert: (mine, theirs) = ("HEAD", stateFile("REVERT_HEAD"))
        case .rebase:
            mine = stateFile("rebase-merge/onto") ?? stateFile("rebase-apply/onto") ?? "HEAD"
            theirs = stateFile("rebase-merge/stopped-sha") ?? stateFile("rebase-apply/original-commit") ?? "HEAD"
        case .applyPatch:
            (mine, theirs) = ("HEAD", nil)
            fallback = "Patch"
        case nil:
            (mine, theirs) = ("HEAD", nil)
        }
        let mineLabel = await label(for: mine, in: repo)
        guard let theirs else { return (mineLabel, ConflictSideLabel(name: fallback, subject: "")) }
        return (mineLabel, await label(for: theirs, in: repo))
    }

    private static func label(for revision: String, in repo: URL) async -> ConflictSideLabel {
        let args = ["log", "-1", "--no-show-signature", "--decorate=full", "--format=%h%x00%D%x00%s", revision, "--"]
        let fields = ((try? await Git.run(args, in: repo)) ?? "")
            .trimmingCharacters(in: .newlines)
            .split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 3 else { return ConflictSideLabel(name: String(revision.prefix(10)), subject: "") }
        let refs = fields[1].components(separatedBy: ", ").map { $0.replacing("HEAD -> ", with: "") }
        func name(_ prefix: String) -> String? {
            refs.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        return ConflictSideLabel(
            name: name("refs/heads/") ?? name("refs/remotes/") ?? name("tag: refs/tags/") ?? fields[0],
            subject: fields[2]
        )
    }
}
