import Foundation
import zlib

/// CRC-32 (the zlib/PNG polynomial), as No-Intro, BPS and UPS use it. zlib's version uses the CPU's
/// CRC instructions: about 30 times faster than a table loop, which matters for 512 MB DS ROMs.
enum Crc32 {
    static func of(_ data: [UInt8]) -> UInt32 { of(Data(data)) }

    static func of(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            update(0, buffer)
        }
    }

    /// The checksum of a file, read in blocks of 4 MB (no memory mapping, so a disk that goes away
    /// gives an error instead of a crash). `checkCancellation` runs between blocks.
    static func ofFile(_ url: URL, checkCancellation: () throws -> Void = {}) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: UInt32 = 0
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            try checkCancellation()
            crc = chunk.withUnsafeBytes { update(crc, $0) }
        }
        return crc
    }

    private static func update(_ crc: UInt32, _ buffer: UnsafeRawBufferPointer) -> UInt32 {
        var value = uLong(crc)
        var rest = buffer
        // zlib takes at most UInt32.max bytes per call.
        while !rest.isEmpty {
            let count = min(rest.count, Int(UInt32.max))
            value = zlib.crc32(value, rest.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(count))
            rest = UnsafeRawBufferPointer(rebasing: rest[count...])
        }
        return UInt32(value)
    }
}
