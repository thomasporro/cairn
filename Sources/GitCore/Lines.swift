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
