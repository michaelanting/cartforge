import Foundation
import Testing
@testable import InjectorCore

/// The checksum behind every project's key, and reading ROMs for adding them.
struct IntakeTests {
    /// The plain table CRC-32 the app used before, as the reference for the zlib version.
    private func referenceCrc(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    @Test func crcMatchesTheReference() {
        #expect(Crc32.of(Array("123456789".utf8)) == 0xCBF4_3926)
        #expect(Crc32.of([UInt8]()) == 0)
        var generator = SystemRandomNumberGenerator()
        for count in [1, 255, 4096, (4 << 20) + 1] {
            let bytes = (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
            #expect(Crc32.of(bytes) == referenceCrc(bytes))
        }
    }

    @Test func fileCrcEqualsMemoryCrc() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = Data((0..<(9 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })  // more than two blocks
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try Crc32.ofFile(url) == Crc32.of(data))
        #expect(throws: CancellationError.self) { try Crc32.ofFile(url) { throw CancellationError() } }
        #expect(throws: (any Error).self) { try Crc32.ofFile(url.appendingPathExtension("missing")) }
    }

    @Test func romFilesSearchesFoldersInNameOrder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sub = folder.appendingPathComponent("More")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["b.gba", "a10.gb", "a2.gb", ".hidden.gba", "notes.txt"] {
            try Data([0]).write(to: folder.appendingPathComponent(name))
        }
        try Data([0]).write(to: sub.appendingPathComponent("c.nds"))
        let names = RomIntake.romFiles(in: [folder]).map(\.lastPathComponent)
        #expect(names == ["a2.gb", "a10.gb", "b.gba", "c.nds"])
    }

    @Test func preparingANonRomFails() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gba")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { try RomIntake.prepare(url) }
    }

    @Test func donorConfigSummaryKeepsKeysNotText() {
        let config = Array("[DMG_COLOR]\nColor0=0x9bbc0f\nColor1 = 0x8bac0f\n; comment\n[Mask]\nDarkEnable0=1\n".utf8)
        #expect(DonorInspector.configSummary(config) == ["[DMG_COLOR] Color0, Color1", "[Mask] DarkEnable0=1"])
    }
}
