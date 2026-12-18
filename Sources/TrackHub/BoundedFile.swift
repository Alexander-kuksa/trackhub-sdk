import Foundation

/// Limits allocation while reading, including when a file grows after stat().
enum BoundedFile {
    enum Failure: Error { case oversized }

    static func read(_ url: URL, maxBytes: Int) throws -> Data {
        guard (1...(8 * 1024 * 1024)).contains(maxBytes) else { throw Failure.oversized }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var result = Data()
        while true {
            let remaining = maxBytes + 1 - result.count
            guard let chunk = try handle.read(upToCount: min(16 * 1024, remaining)), !chunk.isEmpty else {
                return result
            }
            result.append(chunk)
            if result.count > maxBytes { throw Failure.oversized }
        }
    }
}
