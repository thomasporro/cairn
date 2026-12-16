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
        branches
            .filter { !$0.isCurrent }
            .filter { matches(filter, $0.name) }
            .sorted { l, r in
                if l.isLocal != r.isLocal { return l.isLocal }
                return NumericSort.compare(l.name, r.name) < 0
            }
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
