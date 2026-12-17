import Foundation

public enum PatchApplyMode: String, Hashable, Sendable {
    case stage
    case unstage
    case discard

    public var isReverse: Bool {
        self == .unstage || self == .discard
    }
}

public struct DiffHunk: Identifiable, Hashable, Sendable {
    public let indicatorIndex: Int
    public let endIndex: Int
    public let changedLineIndices: Set<Int>

    public var id: Int { indicatorIndex }
}

/// Partial hunk and line patch generator, mirrors src/Models/PatchGenerator.cs and src/Commands/Apply.cs.
public enum PatchGenerator {
    public static func hunks(in diff: TextDiff) -> [DiffHunk] {
        let lines = diff.lines
        var result: [DiffHunk] = []
        var i = 0
        while i < lines.count {
            if lines[i].type == .indicator {
                let start = i
                var end = i
                var changed = Set<Int>()
                var j = i + 1
                while j < lines.count && lines[j].type != .indicator {
                    if lines[j].type == .added || lines[j].type == .deleted {
                        changed.insert(j)
                    }
                    end = j
                    j += 1
                }
                result.append(DiffHunk(indicatorIndex: start, endIndex: end, changedLineIndices: changed))
                i = j
            } else {
                i += 1
            }
        }
        return result
    }

    /// Generates a unified diff patch for an arbitrary subset of changed line indices.
    /// - `revert == false`: forward patch applied onto the old side (`git apply --cached`).
    /// - `revert == true`: reverse patch applied onto the new side (`git apply --cached --reverse` or `git apply --reverse`).
    public static func generate(
        path: String,
        diff: TextDiff,
        selectedLineIndices: Set<Int>,
        revert: Bool
    ) -> Data? {
        guard !selectedLineIndices.isEmpty else { return nil }
        let allHunks = hunks(in: diff)
        var hunkOutputs: [Data] = []
        var cumulativeDelta = 0

        for hunk in allHunks {
            let active = hunk.changedLineIndices.intersection(selectedLineIndices)
            guard !active.isEmpty else { continue }

            let indicator = diff.lines[hunk.indicatorIndex]
            guard let (origOldStart, origNewStart) = parseHunkStarts(indicator.content) else { continue }

            var patchLines: [(prefix: String, line: TextDiffLine)] = []
            var oldCount = 0
            var newCount = 0

            if hunk.endIndex > hunk.indicatorIndex {
                for idx in (hunk.indicatorIndex + 1)...hunk.endIndex {
                    let line = diff.lines[idx]
                    let isSelected = active.contains(idx)

                    switch line.type {
                    case .normal:
                        patchLines.append((" ", line))
                        oldCount += 1
                        newCount += 1

                    case .added:
                        if isSelected {
                            patchLines.append(("+", line))
                            newCount += 1
                        } else if revert {
                            // Unselected addition already exists in current (new) file -> keep as context
                            patchLines.append((" ", line))
                            oldCount += 1
                            newCount += 1
                        }
                        // Unselected addition in forward mode -> omitted

                    case .deleted:
                        if isSelected {
                            patchLines.append(("-", line))
                            oldCount += 1
                        } else if !revert {
                            // Unselected deletion still exists in current (old) file -> keep as context
                            patchLines.append((" ", line))
                            oldCount += 1
                            newCount += 1
                        }
                        // Unselected deletion in reverse mode -> omitted

                    case .indicator, .none:
                        break
                    }
                }
            }

            guard oldCount > 0 || newCount > 0 else { continue }

            let oldStart: Int
            let newStart: Int
            if revert {
                newStart = origNewStart
                oldStart = max(0, origNewStart - cumulativeDelta)
            } else {
                oldStart = origOldStart
                newStart = max(0, origOldStart + cumulativeDelta)
            }
            cumulativeDelta += (newCount - oldCount)

            hunkOutputs.append(Data("@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\n".utf8) + body(of: patchLines))
        }

        guard !hunkOutputs.isEmpty else { return nil }

        let isDeletedFile = revert && diff.newMode == 0 && diff.oldMode != 0
        var patch = "diff --git \"a/\(path)\" \"b/\(path)\"\n"
        if diff.oldMode == 0 && diff.newMode != 0 && !revert {
            patch += "new file mode \(diff.newMode)\n"
            patch += "--- /dev/null\n"
        } else {
            // The new side has no file to patch: git must create it again.
            if isDeletedFile { patch += "deleted file mode \(diff.oldMode)\n" }
            patch += "--- a/\(path)\n"
        }
        patch += isDeletedFile ? "+++ /dev/null\n" : "+++ b/\(path)\n"
        return hunkOutputs.reduce(into: Data(patch.utf8)) { $0.append($1) }
    }

    /// Leaving lines out can put a line without a newline in the middle of the file. It then needs one,
    /// or git joins it with the line after it.
    private static func body(of patchLines: [(prefix: String, line: TextDiffLine)]) -> Data {
        var body = Data()
        func append(_ prefix: String, _ line: TextDiffLine, noNewline: Bool) {
            body.append(contentsOf: prefix.utf8)
            body.append(line.raw ?? Data(line.content.utf8))
            body.append(0x0A)
            if noNewline { body.append(contentsOf: "\\ No newline at end of file\n".utf8) }
        }
        for (i, (prefix, line)) in patchLines.enumerated() {
            let rest = patchLines[(i + 1)...]
            if line.noNewLineEndOfFile, prefix == "-", rest.contains(where: { $0.prefix == " " }) {
                append("-", line, noNewline: false)
            } else if line.noNewLineEndOfFile, prefix == " ", !rest.isEmpty {
                append("-", line, noNewline: true)
                append("+", line, noNewline: false)
            } else {
                append(prefix, line, noNewline: line.noNewLineEndOfFile)
            }
        }
        return body
    }

    private static func parseHunkStarts(_ header: String) -> (Int, Int)? {
        guard header.hasPrefix("@@ -") else { return nil }
        let rest = header.dropFirst(4)
        guard let plusIdx = rest.firstIndex(of: "+") else { return nil }
        let oldPart = rest[..<plusIdx].trimmingCharacters(in: .whitespaces)
        let afterPlus = rest[rest.index(after: plusIdx)...]
        guard let endRange = afterPlus.range(of: " @@") else { return nil }
        let newPart = afterPlus[..<endRange.lowerBound].trimmingCharacters(in: .whitespaces)
        guard let oldStart = Int(oldPart.split(separator: ",").first.map(String.init) ?? ""),
              let newStart = Int(newPart.split(separator: ",").first.map(String.init) ?? "") else {
            return nil
        }
        return (oldStart, newStart)
    }
}

/// Applies a generated patch to the index or working tree, mirrors src/Commands/Apply.cs.
public enum ApplyCommand {
    public static func args(patchPath: String, mode: PatchApplyMode) -> [String] {
        var result = ["apply", "--ignore-whitespace", "--whitespace=nowarn"]
        switch mode {
        case .stage:
            result.append("--cached")
        case .unstage:
            result += ["--cached", "--reverse"]
        case .discard:
            result.append("--reverse")
        }
        result.append(patchPath)
        return result
    }

    /// Stages, unstages or discards the selected lines of `change`.
    public static func apply(
        lines: Set<Int>,
        of change: LocalChange,
        diff: TextDiff,
        mode: PatchApplyMode,
        in repo: URL
    ) async throws {
        // Without its last added line the file is gone, not empty.
        if mode == .unstage, change.index == .added,
           PatchGenerator.hunks(in: diff).allSatisfy({ $0.changedLineIndices.isSubset(of: lines) }) {
            return try await Staging.unstage([change], in: repo)
        }
        guard let patch = PatchGenerator.generate(
            path: change.path, diff: diff, selectedLineIndices: lines, revert: mode.isReverse
        ) else { return }
        try await apply(patch: patch, mode: mode, in: repo)
    }

    public static func apply(patch: Data, mode: PatchApplyMode, in repo: URL) async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-patch-\(UUID().uuidString).patch")
        try patch.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Git.run(args(patchPath: tmp.path, mode: mode), in: repo)
    }
}
