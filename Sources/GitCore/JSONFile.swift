import Foundation

/// Reads a saved JSON file, or returns nil when there is none or it is damaged. A damaged one is
/// copied to `<name>.corrupt` first: the caller goes on with defaults, and its next save overwrites the file.
func loadJSONFile<T: Decodable>(_ type: T.Type, from fileURL: URL) -> T? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    if let value = try? JSONDecoder().decode(type, from: data) { return value }
    try? data.write(to: fileURL.appendingPathExtension("corrupt"))
    return nil
}
