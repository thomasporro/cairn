import Foundation

/// A changed byte range (UTF-8 offsets) within a single diff line's `content`.
public struct InlineChangeSpan: Hashable, Sendable {
    public let start: Int
    public let end: Int

    public var length: Int { end - start }

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// Computes inline token/word-level changed spans for paired deleted and added diff lines.
/// Aligned with SourceGit's `Models/TextInlineChange.cs` and `Commands/Diff.cs`:
/// - Only pairs delete/add blocks of equal length (`deleted.count == added.count`).
/// - Tokenizes Unicode letter/digit runs (splitting on `_`, punctuation, and whitespace).
/// - Uses Myers' linear-space `O((M+N)D)` divide-and-conquer diff algorithm.
/// - Merges adjacent changed spans separated by a single unchanged scalar.
/// - Drops highlights on heavily rewritten lines (`> maxInlineChunksPerLine` spans).
public enum WordDiff {
    /// Lines longer than this (in UTF-8 bytes) skip inline diffing to stay O(1) on minified files.
    public static let maxLineUTF8Bytes = 1024
    /// Maximum inline highlight chunks per line (mirrors SourceGit `Diff.MAX_INLINE_CHUNKS_PER_LINE`).
    public static let maxInlineChunksPerLine = 16

    private struct Token {
        let start: Int
        let end: Int
        let hash: Int
        let isWhitespace: Bool
    }

    /// Computes inline changed spans for all equal-length delete/add blocks in a `TextDiff`.
    /// Returns a map from `TextDiffLine.id` to its changed UTF-8 byte spans.
    public static func computeSpans(for diff: TextDiff) -> [Int: [InlineChangeSpan]] {
        var result: [Int: [InlineChangeSpan]] = [:]
        let lines = diff.lines
        var i = 0
        while i < lines.count {
            if lines[i].type == .deleted {
                let delStart = i
                while i < lines.count && lines[i].type == .deleted { i += 1 }
                let delEnd = i
                let addStart = i
                while i < lines.count && lines[i].type == .added { i += 1 }
                let addEnd = i

                let delCount = delEnd - delStart
                let addCount = addEnd - addStart
                // Mirror SourceGit `Commands/Diff.cs`: only pair blocks of equal size
                // so unrelated lines are not spuriously diffed against each other.
                guard delCount == addCount else { continue }

                for p in 0..<delCount {
                    let oldLine = lines[delStart + p]
                    let newLine = lines[addStart + p]
                    let (oldSpans, newSpans) = diffLines(old: oldLine.content, new: newLine.content)
                    if !oldSpans.isEmpty {
                        result[oldLine.id] = oldSpans
                    }
                    if !newSpans.isEmpty {
                        result[newLine.id] = newSpans
                    }
                }
            } else {
                i += 1
            }
        }
        return result
    }

    /// Computes inline changed UTF-8 byte spans for a single pair of old/new lines.
    public static func diffLines(old: String, new: String) -> (old: [InlineChangeSpan], new: [InlineChangeSpan]) {
        if old == new { return ([], []) }
        let oldBytes = Array(old.utf8)
        let newBytes = Array(new.utf8)
        if oldBytes.isEmpty || newBytes.isEmpty { return ([], []) }
        if oldBytes.count > maxLineUTF8Bytes || newBytes.count > maxLineUTF8Bytes {
            return ([], [])
        }

        let oldTokens = tokenize(old)
        let newTokens = tokenize(new)
        if oldTokens.isEmpty || newTokens.isEmpty { return ([], []) }

        // Trim common prefix
        var prefix = 0
        let minLen = min(oldTokens.count, newTokens.count)
        while prefix < minLen && tokensEqual(oldBytes, oldTokens[prefix], newBytes, newTokens[prefix]) {
            prefix += 1
        }

        // Trim common suffix
        var suffix = 0
        while suffix < (minLen - prefix)
            && tokensEqual(
                oldBytes, oldTokens[oldTokens.count - 1 - suffix],
                newBytes, newTokens[newTokens.count - 1 - suffix]
            )
        {
            suffix += 1
        }

        let oldMidStart = prefix
        let oldMidEnd = oldTokens.count - suffix
        let newMidStart = prefix
        let newMidEnd = newTokens.count - suffix

        var oldMatched = [Bool](repeating: false, count: oldTokens.count)
        var newMatched = [Bool](repeating: false, count: newTokens.count)

        for idx in 0..<prefix {
            oldMatched[idx] = true
            newMatched[idx] = true
        }
        for offset in 0..<suffix {
            oldMatched[oldTokens.count - 1 - offset] = true
            newMatched[newTokens.count - 1 - offset] = true
        }

        let m = oldMidEnd - oldMidStart
        let n = newMidEnd - newMidStart
        if m > 0 && n > 0 {
            let maxD = m + n + 1
            var vForward = [Int](repeating: 0, count: 2 * maxD + 1)
            var vBackward = [Int](repeating: 0, count: 2 * maxD + 1)
            myersLCS(
                oldBytes: oldBytes,
                oldTokens: oldTokens,
                oldStart: oldMidStart,
                oldEnd: oldMidEnd,
                newBytes: newBytes,
                newTokens: newTokens,
                newStart: newMidStart,
                newEnd: newMidEnd,
                offset: maxD,
                vForward: &vForward,
                vBackward: &vBackward,
                oldMatched: &oldMatched,
                newMatched: &newMatched
            )
        }

        // If no non-whitespace token was shared at all, the lines are unrelated;
        // skip inline spans so the whole line isn't double-highlighted.
        let hasSharedContent = (0..<oldTokens.count).contains { oldMatched[$0] && !oldTokens[$0].isWhitespace }
        if !hasSharedContent {
            return ([], [])
        }

        let oldSpans = mergeSingleCharGaps(
            collectSpans(tokens: oldTokens, matched: oldMatched),
            in: oldBytes
        )
        let newSpans = mergeSingleCharGaps(
            collectSpans(tokens: newTokens, matched: newMatched),
            in: newBytes
        )

        // Mirror SourceGit `Diff.MAX_INLINE_CHUNKS_PER_LINE`: avoid noisy confetti highlights.
        if oldSpans.count > maxInlineChunksPerLine || newSpans.count > maxInlineChunksPerLine {
            return ([], [])
        }

        return (oldSpans, newSpans)
    }

    // MARK: - Myers Linear-Space LCS (`O((M+N)D)`, mirrors `TextInlineChange.cs`)

    private static func myersLCS(
        oldBytes: [UInt8],
        oldTokens: [Token],
        oldStart: Int,
        oldEnd: Int,
        newBytes: [UInt8],
        newTokens: [Token],
        newStart: Int,
        newEnd: Int,
        offset: Int,
        vForward: inout [Int],
        vBackward: inout [Int],
        oldMatched: inout [Bool],
        newMatched: inout [Bool]
    ) {
        var aStart = oldStart
        var aEnd = oldEnd
        var bStart = newStart
        var bEnd = newEnd

        // Shrink common prefix/suffix inside subproblem
        while aStart < aEnd && bStart < bEnd
            && tokensEqual(oldBytes, oldTokens[aStart], newBytes, newTokens[bStart])
        {
            oldMatched[aStart] = true
            newMatched[bStart] = true
            aStart += 1
            bStart += 1
        }
        while aStart < aEnd && bStart < bEnd
            && tokensEqual(oldBytes, oldTokens[aEnd - 1], newBytes, newTokens[bEnd - 1])
        {
            oldMatched[aEnd - 1] = true
            newMatched[bEnd - 1] = true
            aEnd -= 1
            bEnd -= 1
        }

        let n = aEnd - aStart
        let m = bEnd - bStart
        if n <= 0 || m <= 0 { return }

        let maxD = (n + m + 1) / 2
        let delta = n - m
        let odd = (delta & 1) != 0

        vForward[offset + 1] = 0
        vBackward[offset + 1] = 0

        for d in 0...maxD {
            // Forward search
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && vForward[offset + k - 1] < vForward[offset + k + 1]) {
                    x = vForward[offset + k + 1]
                } else {
                    x = vForward[offset + k - 1] + 1
                }
                var y = x - k
                let snakeStartX = x
                let snakeStartY = y
                while x < n && y < m
                    && tokensEqual(oldBytes, oldTokens[aStart + x], newBytes, newTokens[bStart + y])
                {
                    x += 1
                    y += 1
                }
                vForward[offset + k] = x

                if odd && k >= (delta - (d - 1)) && k <= (delta + (d - 1)) {
                    let revK = delta - k
                    if x + vBackward[offset + revK] >= n {
                        // Found middle snake: [aStart + snakeStartX ..< aStart + x]
                        for s in 0..<(x - snakeStartX) {
                            oldMatched[aStart + snakeStartX + s] = true
                            newMatched[bStart + snakeStartY + s] = true
                        }
                        myersLCS(
                            oldBytes: oldBytes, oldTokens: oldTokens,
                            oldStart: aStart, oldEnd: aStart + snakeStartX,
                            newBytes: newBytes, newTokens: newTokens,
                            newStart: bStart, newEnd: bStart + snakeStartY,
                            offset: offset, vForward: &vForward, vBackward: &vBackward,
                            oldMatched: &oldMatched, newMatched: &newMatched
                        )
                        myersLCS(
                            oldBytes: oldBytes, oldTokens: oldTokens,
                            oldStart: aStart + x, oldEnd: aEnd,
                            newBytes: newBytes, newTokens: newTokens,
                            newStart: bStart + y, newEnd: bEnd,
                            offset: offset, vForward: &vForward, vBackward: &vBackward,
                            oldMatched: &oldMatched, newMatched: &newMatched
                        )
                        return
                    }
                }
                k += 2
            }

            // Backward search
            k = -d
            while k <= d {
                var u: Int
                if k == -d || (k != d && vBackward[offset + k - 1] < vBackward[offset + k + 1]) {
                    u = vBackward[offset + k + 1]
                } else {
                    u = vBackward[offset + k - 1] + 1
                }
                var v = u - k
                let snakeStartU = u
                let snakeStartV = v
                while u < n && v < m
                    && tokensEqual(oldBytes, oldTokens[aEnd - 1 - u], newBytes, newTokens[bEnd - 1 - v])
                {
                    u += 1
                    v += 1
                }
                vBackward[offset + k] = u

                if !odd && k >= (delta - d) && k <= (delta + d) {
                    let fwdK = delta - k
                    if vForward[offset + fwdK] + u >= n {
                        let midXStart = n - u
                        let midYStart = m - v
                        let midXEnd = n - snakeStartU
                        let midYEnd = m - snakeStartV
                        for s in 0..<(midXEnd - midXStart) {
                            oldMatched[aStart + midXStart + s] = true
                            newMatched[bStart + midYStart + s] = true
                        }
                        myersLCS(
                            oldBytes: oldBytes, oldTokens: oldTokens,
                            oldStart: aStart, oldEnd: aStart + midXStart,
                            newBytes: newBytes, newTokens: newTokens,
                            newStart: bStart, newEnd: bStart + midYStart,
                            offset: offset, vForward: &vForward, vBackward: &vBackward,
                            oldMatched: &oldMatched, newMatched: &newMatched
                        )
                        myersLCS(
                            oldBytes: oldBytes, oldTokens: oldTokens,
                            oldStart: aStart + midXEnd, oldEnd: aEnd,
                            newBytes: newBytes, newTokens: newTokens,
                            newStart: bStart + midYEnd, newEnd: bEnd,
                            offset: offset, vForward: &vForward, vBackward: &vBackward,
                            oldMatched: &oldMatched, newMatched: &newMatched
                        )
                        return
                    }
                }
                k += 2
            }
        }
    }

    // MARK: - Tokenization (mirrors `TextInlineChange.cs` CharCategory)

    private enum ScalarCategory {
        case word       // Unicode letters & digits (not `_`)
        case whitespace // spaces / tabs
        case other      // punctuation, `_`, symbols (each scalar is its own token)
    }

    private static func category(of scalar: Unicode.Scalar) -> ScalarCategory {
        if scalar == " " || scalar == "\t" {
            return .whitespace
        }
        if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
            return .word
        }
        return .other
    }

    private static func tokenize(_ string: String) -> [Token] {
        var tokens: [Token] = []
        tokens.reserveCapacity(min(string.utf8.count, 64))
        let bytes = Array(string.utf8)

        var byteOffset = 0
        var wordStart: Int?

        func flushWord(at endOffset: Int) {
            if let start = wordStart {
                tokens.append(Token(
                    start: start,
                    end: endOffset,
                    hash: fnv1a(bytes, start: start, end: endOffset),
                    isWhitespace: false
                ))
                wordStart = nil
            }
        }

        for scalar in string.unicodeScalars {
            let scalarLen = scalar.utf8.count
            let cat = category(of: scalar)
            switch cat {
            case .word:
                if wordStart == nil {
                    wordStart = byteOffset
                }
            case .whitespace:
                flushWord(at: byteOffset)
                tokens.append(Token(
                    start: byteOffset,
                    end: byteOffset + scalarLen,
                    hash: fnv1a(bytes, start: byteOffset, end: byteOffset + scalarLen),
                    isWhitespace: true
                ))
            case .other:
                flushWord(at: byteOffset)
                tokens.append(Token(
                    start: byteOffset,
                    end: byteOffset + scalarLen,
                    hash: fnv1a(bytes, start: byteOffset, end: byteOffset + scalarLen),
                    isWhitespace: false
                ))
            }
            byteOffset += scalarLen
        }
        flushWord(at: byteOffset)
        return tokens
    }

    private static func fnv1a(_ bytes: [UInt8], start: Int, end: Int) -> Int {
        var hash: UInt64 = 14695981039346656037
        for i in start..<end {
            hash ^= UInt64(bytes[i])
            hash = hash &* 1099511628211
        }
        return Int(truncatingIfNeeded: hash)
    }

    private static func tokensEqual(_ a: [UInt8], _ ta: Token, _ b: [UInt8], _ tb: Token) -> Bool {
        if ta.hash != tb.hash { return false }
        let lenA = ta.end - ta.start
        let lenB = tb.end - tb.start
        if lenA != lenB { return false }
        for k in 0..<lenA {
            if a[ta.start + k] != b[tb.start + k] { return false }
        }
        return true
    }

    private static func collectSpans(tokens: [Token], matched: [Bool]) -> [InlineChangeSpan] {
        var spans: [InlineChangeSpan] = []
        var currentStart: Int?
        var currentEnd = 0

        for idx in 0..<tokens.count {
            if !matched[idx] {
                if currentStart == nil {
                    currentStart = tokens[idx].start
                }
                currentEnd = tokens[idx].end
            } else if let start = currentStart {
                spans.append(InlineChangeSpan(start: start, end: currentEnd))
                currentStart = nil
            }
        }
        if let start = currentStart {
            spans.append(InlineChangeSpan(start: start, end: currentEnd))
        }
        return spans
    }

    /// Merges adjacent changed spans separated by a single unchanged Unicode scalar
    /// (mirrors SourceGit `TextInlineChange.Compare` post-processing).
    private static func mergeSingleCharGaps(_ spans: [InlineChangeSpan], in bytes: [UInt8]) -> [InlineChangeSpan] {
        guard spans.count > 1 else { return spans }
        var merged: [InlineChangeSpan] = [spans[0]]
        for next in spans.dropFirst() {
            let prev = merged[merged.count - 1]
            let gapLen = next.start - prev.end
            if gapLen > 0 && isSingleUTF8Scalar(bytes, start: prev.end, end: next.start) {
                merged[merged.count - 1] = InlineChangeSpan(start: prev.start, end: next.end)
            } else {
                merged.append(next)
            }
        }
        return merged
    }

    private static func isSingleUTF8Scalar(_ bytes: [UInt8], start: Int, end: Int) -> Bool {
        let len = end - start
        guard len >= 1 && len <= 4, start >= 0, end <= bytes.count else { return false }
        let lead = bytes[start]
        if lead < 0x80 { return len == 1 }
        if (lead & 0xE0) == 0xC0 { return len == 2 }
        if (lead & 0xF0) == 0xE0 { return len == 3 }
        if (lead & 0xF8) == 0xF0 { return len == 4 }
        return false
    }
}
