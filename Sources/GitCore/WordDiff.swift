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
/// Uses common-prefix/suffix trimming + bounded LCS DP so huge or minified lines stay O(1).
public enum WordDiff {
    /// Lines longer than this (in UTF-8 bytes) skip inline diffing to stay O(1) on minified files.
    public static let maxLineUTF8Bytes = 1024
    /// Maximum tokens per line fed into the LCS table (keeps DP <= ~65k cells).
    public static let maxTokensPerLine = 256

    private struct Token {
        let start: Int
        let end: Int
        let isWhitespace: Bool
    }

    /// Computes inline changed spans for all paired delete/add blocks in a `TextDiff`.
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
                let pairCount = min(delCount, addCount)
                for p in 0..<pairCount {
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

        let oldTokens = tokenize(oldBytes)
        let newTokens = tokenize(newBytes)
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

        let m = oldMidEnd - oldMidStart
        let n = newMidEnd - newMidStart

        // Guard DP table size
        if m > maxTokensPerLine || n > maxTokensPerLine {
            return ([], [])
        }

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

        if m > 0 && n > 0 {
            // LCS DP table stored flat: (m + 1) x (n + 1)
            let cols = n + 1
            var dp = [Int](repeating: 0, count: (m + 1) * cols)
            for r in stride(from: m - 1, through: 0, by: -1) {
                let ot = oldTokens[oldMidStart + r]
                let rowBase = r * cols
                let nextRowBase = (r + 1) * cols
                for c in stride(from: n - 1, through: 0, by: -1) {
                    let nt = newTokens[newMidStart + c]
                    if tokensEqual(oldBytes, ot, newBytes, nt) {
                        dp[rowBase + c] = dp[nextRowBase + c + 1] + 1
                    } else {
                        dp[rowBase + c] = max(dp[nextRowBase + c], dp[rowBase + c + 1])
                    }
                }
            }

            // Backtrack to mark matched tokens
            var r = 0
            var c = 0
            while r < m && c < n {
                let ot = oldTokens[oldMidStart + r]
                let nt = newTokens[newMidStart + c]
                if tokensEqual(oldBytes, ot, newBytes, nt) {
                    oldMatched[oldMidStart + r] = true
                    newMatched[newMidStart + c] = true
                    r += 1
                    c += 1
                } else if dp[(r + 1) * cols + c] >= dp[r * cols + c + 1] {
                    r += 1
                } else {
                    c += 1
                }
            }
        }

        // If no non-whitespace token was shared at all, the lines are unrelated;
        // skip inline spans so the whole line isn't double-highlighted.
        let hasSharedContent = (0..<oldTokens.count).contains { oldMatched[$0] && !oldTokens[$0].isWhitespace }
        if !hasSharedContent {
            return ([], [])
        }

        return (
            collectSpans(tokens: oldTokens, matched: oldMatched),
            collectSpans(tokens: newTokens, matched: newMatched)
        )
    }

    private static func tokenize(_ bytes: [UInt8]) -> [Token] {
        var tokens: [Token] = []
        tokens.reserveCapacity(min(bytes.count, 64))
        let count = bytes.count
        var i = 0
        while i < count {
            let b = bytes[i]
            if isWordByte(b) {
                let start = i
                i += 1
                while i < count && isWordByte(bytes[i]) { i += 1 }
                tokens.append(Token(start: start, end: i, isWhitespace: false))
            } else if b == 0x20 || b == 0x09 {
                let start = i
                i += 1
                while i < count && (bytes[i] == 0x20 || bytes[i] == 0x09) { i += 1 }
                tokens.append(Token(start: start, end: i, isWhitespace: true))
            } else if b >= 0x80 {
                // Keep multi-byte UTF-8 sequence intact as one token
                let start = i
                i += utf8CharLength(b)
                if i > count { i = count }
                tokens.append(Token(start: start, end: i, isWhitespace: false))
            } else {
                // Single ASCII punctuation/operator
                tokens.append(Token(start: i, end: i + 1, isWhitespace: false))
                i += 1
            }
        }
        return tokens
    }

    private static func isWordByte(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) // 0-9
            || (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x61 && b <= 0x7A) // a-z
            || b == 0x5F // _
    }

    private static func utf8CharLength(_ lead: UInt8) -> Int {
        if lead < 0x80 { return 1 }
        if (lead & 0xE0) == 0xC0 { return 2 }
        if (lead & 0xF0) == 0xE0 { return 3 }
        if (lead & 0xF8) == 0xF0 { return 4 }
        return 1
    }

    private static func tokensEqual(_ a: [UInt8], _ ta: Token, _ b: [UInt8], _ tb: Token) -> Bool {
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
}
