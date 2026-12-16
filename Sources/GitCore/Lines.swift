import Foundation

extension String {
    /// Lines of git output, split at LF with a trailing CR dropped.
    /// Swift treats CRLF as one `Character`, so `split(separator: "\n")` never splits CRLF text.
    func gitLines(omittingEmpty: Bool = true) -> [Substring] {
        utf8.split(separator: 0x0A, omittingEmptySubsequences: omittingEmpty).compactMap { line in
            let text = Substring(line.last == 0x0D ? line.dropLast() : line)
            return omittingEmpty && text.isEmpty ? nil : text
        }
    }
}

extension StringProtocol {
    /// Decodes a path git printed in C quotes (`"a\tb \303\251.txt"`); other paths come back as they are.
    var cUnquoted: String {
        let bytes = Array(utf8)
        guard bytes.count >= 2, bytes.first == UInt8(ascii: "\""), bytes.last == UInt8(ascii: "\"") else {
            return String(self)
        }
        let escapes: [UInt8: UInt8] = [
            UInt8(ascii: "a"): 0x07, UInt8(ascii: "b"): 0x08, UInt8(ascii: "t"): 0x09, UInt8(ascii: "n"): 0x0A,
            UInt8(ascii: "v"): 0x0B, UInt8(ascii: "f"): 0x0C, UInt8(ascii: "r"): 0x0D,
        ]
        let octal = UInt8(ascii: "0")...UInt8(ascii: "7")
        let end = bytes.count - 1
        var out: [UInt8] = []
        var i = 1
        while i < end {
            guard bytes[i] == UInt8(ascii: "\\"), i + 1 < end else {
                out.append(bytes[i])
                i += 1
                continue
            }
            if i + 3 < end, bytes[(i + 1)...(i + 3)].allSatisfy(octal.contains) {
                out.append(bytes[(i + 1)...(i + 3)].reduce(0) { $0 &* 8 &+ ($1 - octal.lowerBound) })
                i += 4
            } else {
                out.append(escapes[bytes[i + 1]] ?? bytes[i + 1])
                i += 2
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
