import CryptoKit
import Foundation

/// Errors shown to the user as they are. The message is looked up in the app's string catalog
/// (Bundle.main), so it follows the user's language; outside the app it stays Dutch.
public struct InjectorError: LocalizedError, CustomStringConvertible {
    public let message: String
    public init(_ message: String.LocalizationValue) { self.message = String(localized: message) }
    public init(verbatim message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

extension Array where Element == UInt8 {
    init(zeros count: Int) { self.init(repeating: 0, count: count) }

    func u16(_ offset: Int) -> UInt16 {
        UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func u32(_ offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[offset + $1]) << (8 * $1) }
    }

    func u64(_ offset: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 | UInt64(self[offset + $1]) << (8 * $1) }
    }

    mutating func put16(_ value: UInt16, at offset: Int) {
        for i in 0..<2 { self[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }

    mutating func put32(_ value: UInt32, at offset: Int) {
        for i in 0..<4 { self[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }

    mutating func put64(_ value: UInt64, at offset: Int) {
        for i in 0..<8 { self[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }

    /// Writes consecutive little-endian u32 words starting at `offset`.
    mutating func putWords(_ words: [UInt32], at offset: Int) {
        for (i, word) in words.enumerated() { put32(word, at: offset + i * 4) }
    }

    mutating func put(_ bytes: [UInt8], at offset: Int) {
        replaceSubrange(offset..<(offset + bytes.count), with: bytes)
    }

    /// Python slice semantics for non-negative bounds: out-of-range ends are clamped.
    func slice(_ start: Int, _ end: Int) -> [UInt8] {
        let lower = Swift.min(start, count)
        let upper = Swift.max(lower, Swift.min(end, count))
        return Array(self[lower..<upper])
    }

    func starts(withASCII text: String) -> Bool {
        count >= text.utf8.count && Array(self[0..<text.utf8.count]) == Array(text.utf8)
    }

    func matches(ascii text: String, at offset: Int) -> Bool {
        offset >= 0 && offset + text.utf8.count <= count
            && Array(self[offset..<(offset + text.utf8.count)]) == Array(text.utf8)
    }

    /// First index of `needle` at or after `from`, or nil.
    func firstIndex(of needle: [UInt8], from: Int = 0) -> Int? {
        guard !needle.isEmpty, count >= needle.count else { return nil }
        let first = needle[0]
        var i = from
        let last = count - needle.count
        return withUnsafeBufferPointer { buffer in
            outer: while i <= last {
                if buffer[i] == first {
                    for j in 1..<needle.count where buffer[i + j] != needle[j] {
                        i += 1
                        continue outer
                    }
                    return i
                }
                i += 1
            }
            return nil
        }
    }

    var sha256: [UInt8] { Array(SHA256.hash(data: self)) }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

func pad(_ length: Int, to alignment: Int) -> Int {
    (alignment - length % alignment) % alignment
}

func align(_ value: Int, _ alignment: Int) -> Int {
    (value + alignment - 1) / alignment * alignment
}

/// ASCII text of `raw`, cut at the first NUL, with non-printable bytes replaced.
func asciiText<C: Collection>(_ raw: C) -> String where C.Element == UInt8 {
    let cut = raw.prefix { $0 != 0 }
    return String(cut.map { (0x20..<0x7F).contains($0) ? Character(UnicodeScalar($0)) : "?" })
        .trimmingCharacters(in: .whitespaces)
}

func readFile(_ url: URL) throws -> [UInt8] {
    do {
        return Array(try Data(contentsOf: url))
    } catch {
        throw InjectorError("Kan \(url.lastPathComponent) niet lezen: \(error.localizedDescription)")
    }
}

func writeFile(_ bytes: [UInt8], to url: URL) throws {
    try Data(bytes).write(to: url, options: .atomic)
}
