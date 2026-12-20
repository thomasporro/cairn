import Foundation

/// Filtering and ordering shared by the command palettes (C# `ViewModels/*CommandPalette.cs`).
/// C# keeps the source order and keeps an item when any of its keys contains the filter,
/// ignoring case; there is no scoring.
public enum PaletteFilter {
    public static func matches(_ filter: String, _ keys: String...) -> Bool {
        filter.isEmpty || keys.contains { $0.localizedCaseInsensitiveContains(filter) }
    }

    /// Branches offered by "Checkout": all but the current one, local first, then `NumericSort`
    /// (C# `CheckoutCommandPalette.UpdateBranches`).
    public static func checkoutBranches(_ branches: [Branch], filter: String) -> [Branch] {
        let sorted = branches
            .filter { !$0.isCurrent }
            .sorted { l, r in
                if l.isLocal != r.isLocal { return l.isLocal }
                return NumericSort.compare(l.name, r.name) < 0
            }
        return ranked(sorted, filter: filter) { [$0.name] }
    }

    /// Tags listed after the branches in the Compare picker (C# `CompareCommandPalette`).
    public static func compareTags(_ tags: [Tag], filter: String) -> [Tag] {
        ranked(tags.sorted { NumericSort.compare($0.name, $1.name) < 0 }, filter: filter) { [$0.name] }
    }

    /// Fuzzy match like VS Code's Quick Open: the query's letters appear in `text` in order, case and
    /// spaces ignored. Higher scores for runs, word starts and the file name; nil when a letter is missing.
    /// `positions` are the matched character offsets, for bold letters. Not in C#, which matches substrings.
    public static func fuzzyMatch(_ query: String, _ text: String) -> (score: Int, positions: [Int])? {
        fuzzyMatch(scalars(query), text)
    }

    /// The query as `fuzzyMatch` compares it: lowercase, no spaces.
    private static func scalars(_ query: String) -> [UInt32] {
        query.lowercased().filter { !$0.isWhitespace }.map { $0.unicodeScalars.first!.value }
    }

    private static func fuzzyMatch(_ q: [UInt32], _ text: String) -> (score: Int, positions: [Int])? {
        guard !q.isEmpty else { return (0, []) }
        // Cheap check first, without allocating: most file paths lack one of the letters.
        if q.allSatisfy({ $0 < 0x80 }) {
            var next = 0
            for byte in text.utf8 where next < q.count && UInt32(asciiLower(byte)) == q[next] { next += 1 }
            guard next == q.count else { return nil }
        }
        // Per character: its lowercase scalar, and 0 other, 1 lowercase, 2 uppercase, 3 word separator.
        var lower: [UInt32] = []
        var kind: [UInt8] = []
        lower.reserveCapacity(text.utf8.count)
        kind.reserveCapacity(text.utf8.count)
        if text.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x0D }) {
            for byte in text.utf8 {
                lower.append(UInt32(asciiLower(byte)))
                kind.append(separators.contains(byte) ? 3 : byte >= 0x61 && byte <= 0x7A ? 1 : byte >= 0x41 && byte <= 0x5A ? 2 : 0)
            }
        } else {
            for c in text {
                lower.append(c.lowercased().unicodeScalars.first!.value)
                let separator = c.isASCII && separators.contains(c.asciiValue!)
                kind.append(separator ? 3 : c.isLowercase ? 1 : c.isUppercase ? 2 : 0)
            }
        }
        guard q.count <= lower.count else { return nil }
        let nameStart = (lower.lastIndex(of: 0x2F) ?? -1) + 1
        func startsWord(_ i: Int) -> Bool {
            i == 0 || kind[i - 1] == 3 || (kind[i] == 2 && kind[i - 1] == 1)
        }
        func score(_ positions: [Int]) -> Int {
            var total = 0
            for (n, i) in positions.enumerated() {
                total += 1
                if n > 0 && positions[n - 1] == i - 1 { total += 5 }
                if i == 0 { total += 10 } else if startsWord(i) { total += 8 }
                if i >= nameStart { total += 2 }
            }
            return total
        }
        var best: [Int]?
        var bestScore = Int.min
        for start in 0...(lower.count - q.count) where lower[start..<start + q.count].elementsEqual(q) {
            let positions = Array(start..<start + q.count)
            let value = score(positions)
            if value > bestScore { (best, bestScore) = (positions, value) }
        }
        // Letters apart: the first must start a word, as in VS Code, so "blame" skips "Li(b)rary/…(l)…(a)…".
        // shortcut: after the first letter each one is taken at its first place; good enough for names and paths
        for start in lower.indices where lower[start] == q[0] && startsWord(start) {
            var positions = [start]
            for i in (start + 1)..<lower.count where positions.count < q.count && lower[i] == q[positions.count] {
                positions.append(i)
            }
            guard positions.count == q.count else { break }
            let value = score(positions)
            if value > bestScore { (best, bestScore) = (positions, value) }
        }
        guard let best else { return nil }
        // Shorter texts win ties, like VS Code.
        return (bestScore * 256 - min(lower.count, 255), best)
    }

    /// `/ \ space _ - .`
    private static let separators: Set<UInt8> = [0x2F, 0x5C, 0x20, 0x5F, 0x2D, 0x2E]

    private static func asciiLower(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    /// Keeps each section's rows together but puts the section with the best match first, so the top row
    /// is the best one, as in VS Code. Sections come in runs, as the palette builds them.
    public static func bestSectionFirst<T>(_ items: [T], filter: String, section: (T) -> String,
                                           keys: (T) -> [String]) -> [T] {
        guard !filter.allSatisfy(\.isWhitespace) else { return items }
        var runs: [[T]] = []
        for item in items {
            if let last = runs.last?.last, section(last) == section(item) { runs[runs.count - 1].append(item) }
            else { runs.append([item]) }
        }
        let q = scalars(filter)
        // Rows come ranked within their section, so the first one is its best.
        func best(_ run: [T]) -> Int {
            run.first.flatMap { item in keys(item).compactMap { fuzzyMatch(q, $0)?.score }.max() } ?? .min
        }
        let ordered = runs.enumerated().map { (index: $0.offset, score: best($0.element), run: $0.element) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return ordered.flatMap(\.run)
    }

    /// `items` that fuzzy match `filter` on any key, best first. Ties and an empty filter keep their order.
    public static func ranked<T>(_ items: [T], filter: String, keys: (T) -> [String]) -> [T] {
        guard !filter.allSatisfy(\.isWhitespace) else { return items }
        let q = scalars(filter)
        var hits: [(index: Int, score: Int, item: T)] = []
        for (index, item) in items.enumerated() {
            let scores = keys(item).compactMap { fuzzyMatch(q, $0)?.score }
            if let score = scores.max() { hits.append((index, score, item)) }
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return hits.map(\.item)
    }
}

/// Natural sort: decimal digit runs compare by length then value, non-digits compare
/// locale-invariantly ignoring case (mirrors C# `Models/NumericSort.cs`).
public enum NumericSort {
    private static func isDecimalDigit(_ c: Character) -> Bool {
        c.isASCII && c.isNumber
    }

    public static func compare(_ s1: String, _ s2: String) -> Int {
        compareASCII(s1, s2) ?? compareCharacters(s1, s2)
    }

    /// Same order without allocating, for the plain ASCII names that make up nearly every list.
    /// Nil when either string needs real character handling.
    private static func compareASCII(_ s1: String, _ s2: String) -> Int? {
        func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
        func lower(_ byte: UInt8) -> UInt8 { byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte }

        let result: Int?? = s1.utf8.withContiguousStorageIfAvailable { a in
            s2.utf8.withContiguousStorageIfAvailable { b -> Int? in
                guard a.allSatisfy({ $0 < 0x80 && $0 != 0x0D }), b.allSatisfy({ $0 < 0x80 && $0 != 0x0D }) else { return nil }
                var i = 0, j = 0
                while i < a.count && j < b.count {
                    let digits = isDigit(a[i])
                    if digits != isDigit(b[j]) { return lower(a[i]) < lower(b[j]) ? -1 : 1 }
                    var end1 = i + 1, end2 = j + 1
                    while end1 < a.count && isDigit(a[end1]) == digits { end1 += 1 }
                    while end2 < b.count && isDigit(b[end2]) == digits { end2 += 1 }
                    if digits && end1 - i != end2 - j { return (end1 - i) - (end2 - j) }
                    while i < end1 && j < end2 {
                        let l = lower(a[i]), r = lower(b[j])
                        if l != r { return l < r ? -1 : 1 }
                        i += 1
                        j += 1
                    }
                    if i < end1 { return 1 }
                    if j < end2 { return -1 }
                }
                return (a.count - i) - (b.count - j)
            } ?? nil
        }
        return result ?? nil
    }

    static func compareCharacters(_ s1: String, _ s2: String) -> Int {
        let a = Array(s1), b = Array(s2)
        var i = 0, j = 0
        while i < a.count && j < b.count {
            let d1 = isDecimalDigit(a[i]), d2 = isDecimalDigit(b[j])
            if d1 != d2 {
                return caseInsensitive(String(a[i]), String(b[j]))
            }
            var n1 = 1
            while i + n1 < a.count && isDecimalDigit(a[i + n1]) == d1 { n1 += 1 }
            var n2 = 1
            while j + n2 < b.count && isDecimalDigit(b[j + n2]) == d2 { n2 += 1 }
            if d1 && n1 != n2 { return n1 - n2 }
            let sub1 = String(a[i..<(i + n1)]), sub2 = String(b[j..<(j + n2)])
            i += n1
            j += n2
            let result = d1 ? (sub1 < sub2 ? -1 : (sub1 > sub2 ? 1 : 0)) : caseInsensitive(sub1, sub2)
            if result != 0 { return result }
        }
        return a.count - b.count
    }

    private static func caseInsensitive(_ l: String, _ r: String) -> Int {
        let ll = l.lowercased()
        let rr = r.lowercased()
        if ll < rr { return -1 }
        if ll > rr { return 1 }
        return 0
    }
}

/// Paths tracked at a revision (C# `Commands/QueryRevisionFileNames.cs`).
public enum RevisionFileNames {
    public static func args(revision: String = "HEAD") -> [String] {
        ["ls-tree", "-r", "--name-only", revision]
    }

    public static func parse(_ output: String) -> [String] {
        output.gitLines().map(\.cUnquoted)
    }

    public static func load(revision: String = "HEAD", in repo: URL) async throws -> [String] {
        parse(try await Git.run(args(revision: revision), in: repo))
    }
}
