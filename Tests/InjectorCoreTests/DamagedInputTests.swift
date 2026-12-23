import Foundation
import Testing
@testable import InjectorCore

/// Damaged or crafted donors, ROMs and CIAs. A Swift trap ends the whole test run, so a test that only
/// calls the code also checks that it does not crash.
struct DamagedInputTests {
    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cartforge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The same "random" numbers in every run.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    // MARK: ROMs

    @Test func romThatBecameShorterGivesAnError() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Game.nds")
        for size in [0, 1, 0x6B] {
            try Data(count: size).write(to: url)
            #expect(throws: InjectorError.self) { try NdsRom.icon(url) }
            #expect(throws: InjectorError.self) { try NdsRom.languageTitles(url) }
        }
        #expect(throws: InjectorError.self) {
            try SaveTransfer.gb(save: [1], rom: [], uniqueId: 0xC1234, shortTitle: "X")
        }
        #expect(GbRom.ramSize([]) == 0)
    }

    // MARK: Banner textures

    /// A CGFX with one 8x8 RGBA8 texture.
    private func texture(width: Int = 8, height: Int = 8, mips: Int = 1, size: Int = 256) -> [UInt8] {
        var data = Array("CGFX".utf8) + [UInt8](repeating: 0, count: 0x400)
        let base = 0x40
        data.put32(0x2000_0011, at: base)
        data.put(Array("TXOB".utf8), at: base + 4)
        data.put32(0x60, at: base + 0x0C)
        data.put(Array("ART".utf8), at: base + 0x0C + 0x60)
        data.put32(UInt32(height), at: base + 0x18)
        data.put32(UInt32(width), at: base + 0x1C)
        data.put32(UInt32(mips), at: base + 0x28)
        data.put32(UInt32(size), at: base + 0x44)
        data.put32(0x80, at: base + 0x48)
        return data
    }

    @Test func textureSizesAreChecked() throws {
        let good = try Cgfx(texture())
        #expect(try good.decode(try #require(good.textures.first)).count == 256)
        // More pixels than data, absurd sizes, not whole tiles.
        for (width, height, size) in [(64, 64, 16), (0x7FFF_FFFF, 0x7FFF_FFFF, 256), (0xFFFF_FFF8, 8, 256), (12, 8, 256), (0, 8, 256)] {
            #expect(try Cgfx(texture(width: width, height: height, size: size)).textures.isEmpty)
        }
    }

    @Test func tooManyMipLevelsAreRefused() throws {
        var cgfx = try Cgfx(texture(mips: 0x7FFF_FFFF))
        let art = try #require(cgfx.textures.first)
        #expect(throws: InjectorError.self) { try cgfx.replace(art, rgba: [UInt8](repeating: 0, count: 256)) }
    }

    @Test func newBannerDonorDropsTheOldSound() throws {
        try #require(AppPaths.support != AppPaths.userSupport)
        defer { try? BannerTemplate.remove(for: .gba) }
        let cgfx = try Cgfx(texture())
        let config = try #require(BannerTemplate.defaultConfig(cgfx))
        try BannerTemplate(cgfx: cgfx, cwav: [1, 2, 3], config: config).save(for: .gba)
        #expect(BannerTemplate.load(for: .gba)?.cwav == [1, 2, 3])
        try BannerTemplate(cgfx: cgfx, cwav: nil, config: config).save(for: .gba)
        let loaded = try #require(BannerTemplate.load(for: .gba))
        #expect(loaded.cwav == nil)
        #expect(loaded.cgfx.data == cgfx.data)
    }

    // MARK: NCCH and RomFS

    private func ncch(code: [UInt8] = [UInt8](repeating: 7, count: 0x40)) throws -> [UInt8] {
        let id = Ncch.titleId(uniqueId: 0xC1234)
        let exheader = [UInt8](repeating: 1, count: Ncch.exheaderFullSize)
        return try Ncch.buildNcch(titleId: id, productCode: "CTR-H-TEST",
                           exheader: Ncch.patchExheader(exheader, titleId: id, appTitle: "TEST", saveDataSize: 0),
                           exefs: Ncch.buildExefs([(".code", code), ("logo", [1, 2, 3])]),
                           romFs: RomFs.build(["/a.bin": [UInt8](repeating: 9, count: 5000)]))
    }

    @Test func truncatedTitleIsRefused() throws {
        let whole = try ncch()
        #expect(try Ncch.parse(whole).romFs.count > 5000)
        for missing in [0x200, 0x1000, whole.count / 2] {
            #expect(throws: InjectorError.self) { try Ncch.parse(Array(whole.dropLast(missing))) }
        }
    }

    @Test func truncatedGbaDonorIsNotStored() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let footer = Array(".CAA".utf8) + [UInt8](repeating: 0, count: 12)
        let whole = try ncch(code: [UInt8](repeating: 7, count: 0x40) + footer)
        let donor = folder.appendingPathComponent("donor.cxi"), template = folder.appendingPathComponent("gba")
        try Data(whole.dropLast(0x1200)).write(to: donor)
        #expect(throws: InjectorError.self) { try GbaTemplate.importDonor(donor, to: template) }
        #expect(!FileManager.default.fileExists(atPath: template.path))
        try Data(whole).write(to: donor)
        try GbaTemplate.importDonor(donor, to: template)
        #expect(GbaTemplate.isInstalled(at: template))
    }

    @Test func manyEntriesForOneBlockAreRefused() throws {
        // Forty small files, then every entry is pointed at the whole data area.
        var files: [String: [UInt8]] = ["/big.bin": [UInt8](repeating: 5, count: 200_000)]
        for i in 0..<40 { files["/f\(i).bin"] = [UInt8](repeating: 1, count: 16) }
        var image = try RomFs.build(files)
        #expect(try RomFs.read(image).count == 41)
        let level3 = align(0x60 + Int(image.u32(0x08)), 0x1000)
        let start = level3 + Int(image.u32(level3 + 0x1C)), end = start + Int(image.u32(level3 + 0x20))
        var entry = start
        while entry < end {
            image.put64(0, at: entry + 0x08)
            image.put64(200_000, at: entry + 0x10)
            entry += 0x20 + align(Int(image.u32(entry + 0x1C)), 4)
        }
        #expect(throws: InjectorError.self) { try RomFs.read(image) }
    }

    // MARK: CIA

    /// A CIA with an empty certificate chain and ticket, a TMD and one content.
    private func cia() throws -> [UInt8] {
        let content = try ncch()
        let header = 4 + 0x13C, chunk = header + 0xC4 + 64 * 0x24
        var tmd = [UInt8](repeating: 0, count: chunk + 48)
        func big(_ value: UInt64, _ size: Int, at offset: Int) {
            for i in 0..<size { tmd[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * (size - 1 - i))) }
        }
        big(0x10004, 4, at: 0)
        big(Ncch.titleId(uniqueId: 0xC1234), 8, at: header + 0x4C)
        big(UInt64(content.count), 8, at: chunk + 8)
        tmd.put(content.sha256, at: chunk + 16)
        var data = [UInt8](repeating: 0, count: align(0x2020, 64))
        data.put32(0x2020, at: 0)
        data.put32(UInt32(tmd.count), at: 0x10)
        data.put64(UInt64(content.count), at: 0x18)
        return data + tmd + [UInt8](repeating: 0, count: pad(tmd.count, to: 64)) + content
    }

    @Test func damagedCiaIsReportedNotACrash() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("game.cia")
        let whole = try cia()
        try Data(whole).write(to: url)
        let report = try CiaVerifier.verify(url)
        #expect(report.ok, "\(report.lines.joined(separator: "\n"))")
        #expect(CiaVerifier.uniqueId(of: url) == 0xC1234)

        for length in stride(from: 0, to: whole.count, by: 509) {
            try Data(whole.prefix(length)).write(to: url)
            #expect((try? CiaVerifier.verify(url))?.ok != true)
            _ = CiaVerifier.uniqueId(of: url)
        }
        // Damage in the headers: sizes and offsets that make no sense.
        var generator = Generator()
        let tmd = align(0x2020, 64), content = tmd + align(0xB64 + 0x30 + 0x40, 64)
        for _ in 0..<400 {
            var data = whole
            for _ in 0..<3 {
                let start = [0, tmd, tmd + 0xB00, content + 0x100, content + 0x100, content + 0xA00].randomElement(using: &generator)!
                data[start + Int.random(in: 0..<0x100, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            try Data(data).write(to: url)
            _ = try? CiaVerifier.verify(url)
            _ = try? Ncch.parseTitle(url)
            _ = CiaVerifier.uniqueId(of: url)
        }
    }

    @Test func otherFilesHaveNoUniqueId() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("game.cia")
        #expect(CiaVerifier.uniqueId(of: url) == nil)
        try Data("not a CIA, but longer than a header would be".utf8).write(to: url)
        #expect(CiaVerifier.uniqueId(of: url) == nil)
    }
}
