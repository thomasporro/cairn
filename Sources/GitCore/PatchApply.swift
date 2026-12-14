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
    ) -> String? {
        guard !selectedLineIndices.isEmpty else { return nil }
        let allHunks = hunks(in: diff)
        var hunkOutputs: [String] = []
        var cumulativeDelta = 0

        for hunk in allHunks {
            let active = hunk.changedLineIndices.intersection(selectedLineIndices)
            guard !active.isEmpty else { continue }

            let indicator = diff.lines[hunk.indicatorIndex]
            guard let (origOldStart, origNewStart) = parseHunkStarts(indicator.content) else { continue }

            var bodyLines: [String] = []
            var oldCount = 0
            var newCount = 0

            if hunk.endIndex > hunk.indicatorIndex {
                for idx in (hunk.indicatorIndex + 1)...hunk.endIndex {
                    let line = diff.lines[idx]
                    let isSelected = active.contains(idx)

                    switch line.type {
                    case .normal:
                        bodyLines.append(formatLine(prefix: " ", line: line))
                        oldCount += 1
                        newCount += 1

                    case .added:
                        if isSelected {
                            bodyLines.append(formatLine(prefix: "+", line: line))
                            newCount += 1
                        } else if revert {
                            // Unselected addition already exists in current (new) file -> keep as context
                            bodyLines.append(formatLine(prefix: " ", line: line))
                            oldCount += 1
                            newCount += 1
                        }
                        // Unselected addition in forward mode -> omitted

                    case .deleted:
                        if isSelected {
                            bodyLines.append(formatLine(prefix: "-", line: line))
                            oldCount += 1
                        } else if !revert {
                            // Unselected deletion still exists in current (old) file -> keep as context
                            bodyLines.append(formatLine(prefix: " ", line: line))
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

            var section = "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\n"
            section += bodyLines.joined()
            hunkOutputs.append(section)
        }

        guard !hunkOutputs.isEmpty else { return nil }

        var patch = "diff --git \"a/\(path)\" \"b/\(path)\"\n"
        if diff.oldMode == 0 && diff.newMode != 0 && !revert {
            patch += "new file mode \(diff.newMode)\n"
            patch += "--- /dev/null\n"
        } else {
            patch += "--- a/\(path)\n"
        }
        patch += "+++ b/\(path)\n"
        patch += hunkOutputs.joined()
        return patch
    }

    private static func formatLine(prefix: String, line: TextDiffLine) -> String {
        var out = "\(prefix)\(line.content)\n"
        if line.noNewLineEndOfFile {
            out += "\\ No newline at end of file\n"
        }
        return out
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

    public static func apply(patch: String, mode: PatchApplyMode, in repo: URL) async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sourcegit-patch-\(UUID().uuidString).patch")
        try patch.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Git.run(args(patchPath: tmp.path, mode: mode), in: repo)
    }
}
