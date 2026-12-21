import Foundation
import Testing
@testable import InjectorCore

/// Golden values from ciaGoober's GbaTests.cs (MIT), so the Swift port matches its output.
struct GbaTests {
    @Test(arguments: [
        (GbaSaveType.eeprom8K, 0x200, 0x30000), (.eeprom64K, 0x2000, 0x30000),
        (.flash512Panasonic, 0x10000, 0x30000), (.flash1MMacronixRtc, 0x20000, 0x40400),
        (.flash1MSanyo, 0x20000, 0x40400), (.sram256K, 0x8000, 0x30000), (.none, 0, 0x30000),
    ])
    func saveSizes(type: GbaSaveType, bytes: Int, sdSize: Int) {
        #expect(type.saveBytes == bytes)
        #expect(type.sdSaveSize == sdSize)
    }

    @Test(arguments: [
        ("BTSE", "EEPROM_V120", 0x400, GbaSaveType.eeprom8K),
        ("BTSE", "EEPROM_V124", 0x400, .eeprom64K),
        ("BTSE", "SRAM_V113", 0x400, .sram256K),
        ("BTSE", "SRAM_F_V100", 0x400, .sram256K),
        ("BTSE", "FLASH_V126", 0x400, .flash512Panasonic),
        ("BTSE", "FLASH512_V131", 0x400, .flash512Panasonic),
        ("BTSE", "FLASH1M_V103", 0x400, .flash1MMacronix),
        ("BTSE", "FLASH1M_V103 SIIRTC_V", 0x400, .flash1MMacronixRtc),
        ("BTSE", "FLASH512_V131 SIIRTC_V", 0x400, .flash512PanasonicRtc),
        ("BTSE", "", 0x400, .none),
        ("BTSE", "EEPROM_V12 SRAM_F_V102", 0x400, .sram256K),
        ("BTSE", "EEPROM_V124", 0x1000010, .eeprom64KLargeRom),
        ("1BCE", "FLASH1M_V103", 0x400, .eeprom64K),
    ])
    func detectsSaveType(gameCode: String, signatures: String, size: Int, expected: GbaSaveType) {
        #expect(GbaSaveType.detect(Self.makeRom(gameCode, signatures, size)) == expected)
    }

    @Test(arguments: [
        (GbaScreen.bright, GbaGhosting.default, "b7837b930506474a180b68885d458948c4491a9d1b4f3814ad96ea2ac45acb0b"),
        (.vc, .default, "0d6b5e07de9eae548cd012d40848183c8d56a18f79f796ec61f6b5e2ceb89fd8"),
        (.corrected, .default, "d0046618205df26f5fb7119a5c972e95056d7ec350b14bbfc0ea2a43f5e810c4"),
        (.corrected, .off, "974066641b6861cd3eec148d3f3b007c9f3c6dd93791122b5a47c18c57bba680"),
    ])
    func buildsCodeFooter(screen: GbaScreen, ghosting: GbaGhosting, sha256: String) throws {
        let code = try GbaFooter.buildCode(rom: Self.footerRom(), saveType: .flash1MMacronixRtc,
                                           screen: screen, ghosting: ghosting.value)
        #expect(code.sha256.hex == sha256)
    }

    @Test func buildsCxi() throws {
        var romFs = [UInt8](repeating: 0, count: 0x400)
        romFs.put(Array("IVFC".utf8), at: 0)
        romFs.put32(0x1C0, at: 8)
        let template = GbaTemplate(exheader: (0..<0x800).map { UInt8(truncatingIfNeeded: $0) }, romFs: romFs,
                                   logo: Array(String(repeating: "LOGO", count: 16).utf8))
        let rom = Self.footerRom()
        let cxi = try Builder.gbaCxi(rom: rom, saveType: GbaSaveType.detect(rom), screen: .corrected,
                                     ghosting: GbaGhosting.default.value, banner: Array("CBMD".utf8) + (0..<60).map { UInt8($0) },
                                     smdh: Array("SMDH".utf8) + (0..<100).map { UInt8($0) }, template: template,
                                     uniqueId: 0xFF401, gameCode: "BTSE")
        #expect(cxi.sha256.hex == "61f0a605f5081e0e8f981d425387abfb1080116d757e65dad1aa02d3a6bf751e")
    }

    /// Header with a valid checksum, then each signature 0x20 bytes apart from 0x200.
    static func makeRom(_ gameCode: String, _ signatures: String, _ size: Int) -> [UInt8] {
        var rom = [UInt8](repeating: 0, count: size)
        rom.put(Array("TESTGAME".utf8), at: 0xA0)
        rom.put(Array(gameCode.utf8), at: 0xAC)
        rom.put(Array("01".utf8), at: 0xB0)
        rom[0xB2] = 0x96
        let sum = rom[0xA0..<0xBD].reduce(0) { $0 + Int($1) }
        rom[0xBD] = UInt8(truncatingIfNeeded: -sum - 0x19)
        var at = 0x200
        for signature in signatures.split(separator: " ") {
            rom.put(Array(signature.utf8), at: at)
            at += 0x20
        }
        return rom
    }

    /// Odd size so .code pads the ROM to 16 bytes.
    static func footerRom() -> [UInt8] { makeRom("BTSE", "FLASH1M_V103 SIIRTC_V", 0x400) + [1, 2, 3] }
}

struct RomFsTests {
    @Test func roundTrips() throws {
        let files: [String: [UInt8]] = [
            "/config.ini": Array("[x]\n".utf8), "/rom/Game.gbc": [UInt8](repeating: 7, count: 0x5000),
            "/shaders/a.shbin": [1, 2, 3], "/shaders/B.shbin": [], "/Game.gbc.patch": Array(";\r\n".utf8),
        ]
        let image = try RomFs.build(files)
        #expect(try RomFs.read(image) == files)
        #expect(try RomFs.build(RomFs.read(image)) == image)
    }
}

struct GbVcTests {
    /// A donor built the way the importer expects, then a game built from it.
    @Test func importsDonorAndBuildsCxi() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var donorGame = [UInt8](repeating: 0, count: 0x8000)
        donorGame.put(Array("DONOR".utf8), at: 0x134)
        donorGame[0x143] = 0x80
        var sum = 0
        for value in donorGame[0x134..<0x14D] { sum = sum - Int(value) - 1 }
        donorGame[0x14D] = UInt8(truncatingIfNeeded: sum)
        let romFs = try RomFs.build([
            "/config.ini": Array("[GB]\n".utf8), "/rom/DONOR.gbc": donorGame, "/DONOR.gbc.patch": [1],
        ])
        var exheader = [UInt8](repeating: 0, count: 0x800)
        exheader.put64(0x8000, at: 0x1C0)
        let exefs = try Ncch.buildExefs([(".code", [0xAA, 0xBB]), ("logo", [1, 2, 3, 4])])
        let ncch = try Ncch.buildNcch(titleId: 0x0004000000123400, productCode: "CTR-N-QAAA",
                                      exheader: exheader, exefs: exefs, romFs: romFs)
        let donor = folder.appendingPathComponent("donor.cxi")
        try Data(ncch).write(to: donor)
        let templateFolder = folder.appendingPathComponent("template")
        try GbVcTemplate.importDonor(donor, to: templateFolder)
        let template = try GbVcTemplate.load(from: templateFolder)
        #expect(template.romName == "/rom/DONOR.gbc")
        #expect(template.files.keys.sorted() == ["/config.ini"])

        var game = donorGame
        game[0x149] = 3  // 32 KiB RAM
        let cxi = try Builder.gbCxi(rom: game, banner: [9], smdh: [8], template: template, uniqueId: 0xC0001,
                                    gameCode: "CGBH")
        let parts = try Ncch.parse(cxi)
        #expect(parts.titleId == 0x00040000_0C000100)
        #expect(parts.productCode == "CTR-H-CGBH")
        #expect(parts.exefsFiles[".code"] == [0xAA, 0xBB])
        #expect(parts.exheader.u64(0x1C0) == 0x20000)  // 0x8000 doubled until 2 * 0x8000 + 0x1000 fits
        let files = try RomFs.read(parts.romFs)
        #expect(files["/rom/DONOR.gbc"] == game)
        #expect(files["/DONOR.gbc.patch"] == Array(";Format Sample\r\n;no patches for this game\r\n".utf8))
    }
}

struct OptionTests {
    static let config = Array("""
        ;\u{93}DMG\r
        [DMG_COLOR]\r
        Color0 = c23,31,4\t;R,G,B (0~31)\r
        Color1 = c19,29,5\r
        Color2 = c11,17,8\r
        Color3 = c9,9,9\r
        ColorLCD = c20,27,7\t;LCD\r
        \r
        [DMG_COLOR_GRAY]\r
        Color0 = c25,25,21\r
        ColorLCD = c25,25,21\t;LCD\r
        \r
        [Mask]\r
        DarkEnable0 = 1\r
        MotionBEnable0 = 0\r
        Dark0 = 7\t\t;0~10\r
        [CGB]\r
        Width = 267\r
        """.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })

    @Test func keepsConfigWithoutOptions() {
        #expect(VcConfig.apply(GbOptions(), to: Self.config) == Self.config)
    }

    @Test func writesPaletteAndMask() {
        var options = GbOptions()
        options.palette = GbPalette.presets.first { $0.id == "grayscale" }
        options.darkFilter = false
        options.motionBlur = true
        let text = String(decoding: VcConfig.apply(options, to: Self.config), as: UTF8.self)
        #expect(text.contains("[DMG_COLOR]\r\nColor0 = c31,31,31\t;R,G,B (0~31)\r\n"))
        #expect(text.contains("Color3 = c0,0,0\r\nColorLCD = c31,31,31\t;LCD\r\n"))
        // Missing keys are added at the end of their section.
        #expect(text.contains("[DMG_COLOR_GRAY]\r\nColor0 = c31,31,31\r\nColorLCD = c31,31,31\t;LCD\r\nColor1 = c21,21,21\r\n"))
        #expect(text.contains("DarkEnable0 = 0\r\nMotionBEnable0 = 1\r\nDark0 = 7"))
        #expect(text.contains("DarkEnable2 = 0"))
        #expect(text.contains("[CGB]\r\nWidth = 267"))
        // The non-ASCII Shift-JIS byte survives.
        #expect(VcConfig.apply(options, to: Self.config)[1] == 0x93)
    }

    @Test func appliesIps() throws {
        var patch = Array("PATCH".utf8)
        patch += [0x00, 0x00, 0x02, 0x00, 0x02, 0xAA, 0xBB]  // write AA BB at 2
        patch += [0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x03, 0xCC]  // RLE: 3x CC at 8 (grows the ROM)
        patch += Array("EOF".utf8)
        let rom: [UInt8] = [0, 1, 2, 3, 4, 5]
        #expect(try Ips.apply(patch, to: rom) == [0, 1, 0xAA, 0xBB, 4, 5, 0, 0, 0xCC, 0xCC, 0xCC])
        #expect(throws: InjectorError.self) { try Ips.apply(Array("NOPE".utf8), to: rom) }
    }

    @Test func forcesDmgModeOnlyForDualModeGames() {
        var rom = [UInt8](repeating: 0, count: 0x150)
        rom[0x143] = 0x80
        let forced = GbRom.forcingDmg(rom)
        #expect(forced[0x143] == 0)
        #expect(GbRom.headerValid(forced))
        rom[0x143] = 0xC0
        #expect(GbRom.forcingDmg(rom) == rom)
    }

    @Test func mapsSdPathToFtp() {
        #expect(FtpUpload.remotePath(forSdPath: "sd:/roms/nds/Game.nds") == "/roms/nds/Game.nds")
    }
}

struct SaveTransferTests {
    @Test func stripsDesmumeFooterAndPlacesNdsSave() throws {
        let raw = [UInt8](repeating: 0xAB, count: 0x80000)
        let footer = Array("|<--Snip above here to create a raw sav by excluding this DeSmuME savedata footer:".utf8)
            + [UInt8](repeating: 0, count: 24) + Array("|-DESMUME SAVE-|".utf8)
        #expect(footer.count == 122)
        let plan = try SaveTransfer.nds(save: raw + footer, romSdPath: "sd:/roms/nds/HeartGold.nds")
        #expect(plan.files.count == 1)
        #expect(plan.files[0].sdPath == "/roms/nds/saves/HeartGold.sav")
        #expect(plan.files[0].data == raw)
    }

    @Test func convertsMgbaFlashSaveWithRtc() throws {
        let save = [UInt8](repeating: 0x11, count: 0x20000) + [UInt8](repeating: 0x22, count: 16)
        let date = Date(timeIntervalSince1970: 0)
        let plan = try SaveTransfer.gba(save: save, saveType: .flash1MMacronixRtc, uniqueId: 0xEC7AB,
                                        shortTitle: "Pokémon Emerald", date: date)
        #expect(plan.files[0].sdPath.hasPrefix("/3ds/Checkpoint/saves/0xEC7AB Pokémon Emerald/CartForge "))
        #expect(plan.files[0].sdPath.hasSuffix("/00000001.sav"))
        #expect(plan.files[0].data == [UInt8](repeating: 0x11, count: 0x20000))
        #expect(plan.files[1].sdPath == "/gm9/in/Pokemon Emerald.sav")
    }

    @Test func swapsEepromBlocksForCheckpointOnly() throws {
        let save = (0..<512).map { UInt8($0 & 0xFF) }
        let plan = try SaveTransfer.gba(save: save, saveType: .eeprom8K, uniqueId: 0xC0001, shortTitle: "X")
        #expect(Array(plan.files[0].data.prefix(8)) == [7, 6, 5, 4, 3, 2, 1, 0])
        #expect(plan.files[1].data == save)
    }

    @Test func buildsGbSavDatWithClock() throws {
        var rom = [UInt8](repeating: 0, count: 0x150)
        rom[0x147] = 0x10  // MBC3 + TIMER + RAM + battery
        rom[0x149] = 0x03  // 32 KiB
        let emulator = [UInt8](repeating: 5, count: 0x8000) + [UInt8](repeating: 9, count: 48)
        let plan = try SaveTransfer.gb(save: emulator, rom: rom, uniqueId: 0xC1234, shortTitle: "Crystal: Test!")
        #expect(plan.files[0].sdPath.contains("/0xC1234 Crystal  Test/CartForge "))
        #expect(plan.files[0].data.count == 0x8000 + 16)
        #expect(Array(plan.files[0].data.suffix(16)) == [UInt8](repeating: 9, count: 16))
    }
}

struct TextureTests {
    @Test func roundTripsLinearFormats() throws {
        var rgba = [UInt8](repeating: 0, count: 16 * 8 * 4)
        for i in 0..<(16 * 8) { rgba[i * 4] = UInt8(i); rgba[i * 4 + 1] = UInt8(255 - i); rgba[i * 4 + 2] = 7; rgba[i * 4 + 3] = 200 }
        for format in [TextureFormat.rgba8, .la8, .l8] {
            let encoded = try TextureCodec.encode(rgba, width: 16, height: 8, format: format)
            let decoded = try TextureCodec.decode(encoded, width: 16, height: 8, format: format)
            let again = try TextureCodec.encode(decoded, width: 16, height: 8, format: format)
            #expect(encoded == again)
        }
        let exact = try TextureCodec.decode(TextureCodec.encode(rgba, width: 16, height: 8, format: .rgba8),
                                            width: 16, height: 8, format: .rgba8)
        #expect(exact == rgba)
    }

    @Test func etc1KeepsColorsClose() throws {
        var rgba = [UInt8](repeating: 255, count: 16 * 16 * 4)
        for y in 0..<16 { for x in 0..<16 {
            let o = (y * 16 + x) * 4
            rgba[o] = UInt8(x * 16); rgba[o + 1] = UInt8(y * 16); rgba[o + 2] = 128; rgba[o + 3] = x < 8 ? 255 : 0
        } }
        for alpha in [false, true] {
            let format: TextureFormat = alpha ? .etc1a4 : .etc1
            let encoded = try TextureCodec.encode(rgba, width: 16, height: 16, format: format)
            #expect(encoded.count == 16 * 16 * format.bitsPerPixel / 8)
            let decoded = try TextureCodec.decode(encoded, width: 16, height: 16, format: format)
            var worst = 0
            for i in 0..<(16 * 16) { for c in 0..<3 { worst = max(worst, abs(Int(decoded[i * 4 + c]) - Int(rgba[i * 4 + c]))) } }
            #expect(worst < 40)
            if alpha { #expect(decoded[3] == 255 && decoded[15 * 4 + 3] == 0) }
        }
    }
}

struct TitleTests {
    @Test(arguments: [
        ("Pokemon - Emerald Version (USA, Europe)", "Pokémon Emerald Version", "Pokémon Emerald Version"),
        ("Legend of Zelda, The - The Minish Cap (Europe) (En,Fr,De,Es,It)", "The Legend of Zelda",
         "The Legend of Zelda: The Minish Cap"),
        ("Metroid Fusion (USA)", "Metroid Fusion", "Metroid Fusion"),
        ("Mario Kart - Super Circuit (USA)", "Mario Kart: Super Circuit", "Mario Kart: Super Circuit"),
    ])
    func makesReadableTitles(name: String, short: String, long: String) {
        let titles = Titles.fromNoIntro(name)
        #expect(titles.short == short)
        #expect(titles.long == long)
    }
}

struct SaveRoundTripTests {
    private func card() throws -> SdCardAccess {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Nintendo 3DS"), withIntermediateDirectories: true)
        return SdCardAccess(root: root)
    }

    private func rom(_ system: GameSystem, _ name: String) -> RomInfo {
        RomInfo(url: URL(fileURLWithPath: "/tmp/\(name)"), system: system, gameCode: "TEST",
                titleLines: ["Test", "Test", ""], internalTitle: "TEST")
    }

    @Test func ndsSaveGoesBackAndForth() async throws {
        let sd = try card()
        let save = (0..<4096).map { UInt8($0 & 0xFF) }
        let plan = try SaveTransfer.nds(save: save, romSdPath: "sd:/roms/nds/Game.nds")
        try await SaveTransfer.put(plan, to: sd) { _ in }
        let pulled = try await SaveTransfer.pull(rom: rom(.nds, "Game.nds"), uniqueId: 0xFF400,
                                                 ndsSdPath: "sd:/roms/nds/Game.nds", gbaSaveType: nil, from: sd)
        #expect(pulled.data == save)
    }

    @Test(arguments: [GbaSaveType.eeprom8K, .flash1MMacronixRtc])
    func gbaSaveGoesBackAndForth(type: GbaSaveType) async throws {
        let sd = try card()
        let save = (0..<type.saveBytes).map { UInt8(($0 * 7) & 0xFF) }
        let plan = try SaveTransfer.gba(save: save, saveType: type, uniqueId: 0xC1234, shortTitle: "Game")
        try await SaveTransfer.put(plan, to: sd) { _ in }
        let pulled = try await SaveTransfer.pull(rom: rom(.gba, "Game.gba"), uniqueId: 0xC1234, ndsSdPath: "",
                                                 gbaSaveType: type, from: sd)
        #expect(pulled.data == save)
    }

    @Test func missingCheckpointBackupIsExplained() async throws {
        let sd = try card()
        await #expect(throws: InjectorError.self) {
            _ = try await SaveTransfer.pull(rom: rom(.gb, "Game.gbc"), uniqueId: 0xC0001, ndsSdPath: "",
                                            gbaSaveType: nil, from: sd)
        }
    }
}

struct NameAndFolderTests {
    @Test func titlesArePrecomposed() {
        let decomposed = "Poke\u{0301}mon - Emerald Version (USA)"
        let titles = Titles.fromNoIntro(decomposed)
        #expect(titles.long.unicodeScalars.contains { $0.value == 0xE9 })
        #expect(!titles.long.unicodeScalars.contains { $0.value == 0x301 })
    }

    @Test func checkpointBackupGoesIntoExistingFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let existing = root.appendingPathComponent("3ds/Checkpoint/saves/0xC1234 Pokemon Emerald")
        try FileManager.default.createDirectory(at: existing.appendingPathComponent("20261221-120000"),
                                                withIntermediateDirectories: true)
        let sd = SdCardAccess(root: root)
        let plan = try SaveTransfer.gba(save: [UInt8](repeating: 1, count: 0x20000), saveType: .flash1MMacronix,
                                        uniqueId: 0xC1234, shortTitle: "Pokémon Emerald Version")
        let placed = try await SaveTransfer.put(plan, to: sd) { _ in }
        #expect(placed.checkpointFolder == "/3ds/Checkpoint/saves/0xC1234 Pokemon Emerald")
        let backups = try FileManager.default.contentsOfDirectory(atPath: existing.path)
        #expect(backups.contains { $0.hasPrefix("CartForge ") })
    }

    @Test func sameRomKeepsItsIdUnderAnotherName() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = Data((0..<4096).map { UInt8($0 & 0xFF) })
        let a = folder.appendingPathComponent("Game.gba"), b = folder.appendingPathComponent("Game (Copy).gba")
        try data.write(to: a)
        try data.write(to: b)
        let info = { (url: URL) in RomInfo(url: url, system: .gba, gameCode: "ABCE", titleLines: ["", "", ""], internalTitle: "") }
        #expect(IdRegistry.key(for: info(a)) == IdRegistry.key(for: info(b)))
    }
}

struct PatchFormatTests {
    private func number(_ value: Int) -> [UInt8] {
        var data = value, out: [UInt8] = []
        while true {
            let x = UInt8(data & 0x7F)
            data >>= 7
            if data == 0 { out.append(0x80 | x); return out }
            out.append(x)
            data -= 1
        }
    }

    private func footer(_ body: [UInt8], _ source: [UInt8], _ target: [UInt8]) -> [UInt8] {
        var crcs = [UInt8](repeating: 0, count: 8)
        crcs.put32(Crc32.of(source), at: 0)
        crcs.put32(Crc32.of(target), at: 4)
        var patch = body + crcs
        var own = [UInt8](repeating: 0, count: 4)
        own.put32(Crc32.of(patch), at: 0)
        patch += own
        return patch
    }

    @Test func appliesBps() throws {
        let source: [UInt8] = Array("Hello, Game Boy!".utf8)
        let target: [UInt8] = Array("Hello, Pokemon!!".utf8)
        // SourceRead 7 bytes, then TargetRead the remaining 9.
        var body = Array("BPS1".utf8) + number(source.count) + number(target.count) + number(0)
        body += number(((7 - 1) << 2) | 0)
        body += number(((9 - 1) << 2) | 1) + Array(target[7...])
        let patch = footer(body, source, target)
        #expect(try RomPatch.apply(patch, to: source) == target)
        #expect(throws: InjectorError.self) { try RomPatch.apply(patch, to: Array("Other ROM here!!".utf8)) }
    }

    @Test func appliesUps() throws {
        let source: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let target: [UInt8] = [1, 2, 9, 4, 5, 6, 7, 8]
        var body = Array("UPS1".utf8) + number(source.count) + number(target.count)
        body += number(2) + [3 ^ 9, 0]  // skip 2, XOR one byte, terminator
        let patch = footer(body, source, target)
        #expect(try RomPatch.apply(patch, to: source) == target)
    }
}

struct NetworkParsingTests {
    @Test func readsCurlProgress() {
        let seen = Box()
        let parser = ProgressParser { seen.value = $0 }
        parser.feed(Data("\r##########                    12.5%\r###########################  45,0%".utf8))
        parser.feed(Data("\ncurl: (7) Failed to connect to 192.168.1.9 port 5000\n".utf8))
        #expect(abs(seen.value - 0.45) < 0.0001)
        #expect(parser.errorText == "curl: (7) Failed to connect to 192.168.1.9 port 5000")
    }

    final class Box: @unchecked Sendable { var value = 0.0 }
}

struct DsExtrasTests {
    @Test func writesForwarderSettings() {
        var settings = DsGameSettings()
        #expect(settings.isDefault)
        settings.boostCpu = 1
        settings.widescreen = 1
        #expect(!settings.isDefault)
        #expect(settings.iniText.contains("[GAMESETTINGS]\nDSI_MODE = -1\nBOOST_CPU = 1\n"))
        #expect(settings.iniText.contains("WIDESCREEN = 1"))
        #expect(DsGameSettings.sdPath(forRom: "sd:/roms/nds/Game (USA).nds")
                == "/_nds/ntr-forwarder/gamesettings/Game (USA).nds.ini")
    }

    @Test func findsInstalledTitles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let id0 = String(repeating: "a", count: 32), id1 = String(repeating: "b", count: 32)
        for name in ["0e0bfe00", "000ff400", "notatitle"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("Nintendo 3DS/\(id0)/\(id1)/title/00040000/\(name)"),
                withIntermediateDirectories: true)
        }
        let ids = try await InstalledTitles.uniqueIds(on: SdCardAccess(root: root))
        #expect(ids == [0xE0BFE, 0xFF4])
    }
}

struct RegistryMatchingTests {
    @Test func olderFileNameEntriesCountAsTheSameGame() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Game (USA).gba")
        try Data((0..<512).map { UInt8($0 & 0xFF) }).write(to: url)
        let rom = RomInfo(url: url, system: .gba, gameCode: "BPEE", titleLines: ["", "", ""], internalTitle: "")
        #expect(IdRegistry.isSameGame("gba:BPEE:Game.gba", rom))           // old key, other file name
        #expect(IdRegistry.isSameGame(IdRegistry.key(for: rom), rom))       // same contents
        #expect(!IdRegistry.isSameGame("gba:BPEE:DEADBEEF", rom))           // a hack: other contents
        #expect(!IdRegistry.isSameGame("gba:AXVE:Game.gba", rom))           // another game
    }
}

struct CheckpointFolderTests {
    @Test func prefersCheckpointsPrecomposedFolder() {
        let decomposed = "0xF8DDB Poke\u{0301}mon Emerald Version", precomposed = "0xF8DDB Pok\u{00E9}mon Emerald Version"
        let chosen = SaveTransfer.checkpointMatch(in: [decomposed, "0xAAAAA Other", precomposed], prefix: "0XF8DDB ")
        #expect(chosen.map { Array($0.unicodeScalars) } == Array(precomposed.unicodeScalars))
    }
}

struct CheckpointOwnFolderTests {
    @Test func prefersTheFolderWithCheckpointsOwnBackups() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let saves = root.appendingPathComponent("3ds/Checkpoint/saves")
        let decomposed = "0xF8DDB Poke\u{0301}mon Emerald Version", precomposed = "0xF8DDB Pok\u{00E9}mon Emerald Version"
        try FileManager.default.createDirectory(at: saves.appendingPathComponent(precomposed).appendingPathComponent("NSUI 20261221-230115"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: saves.appendingPathComponent(decomposed).appendingPathComponent("20261221-223055"),
                                                withIntermediateDirectories: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: saves.path)
        // Some file systems store one spelling for both; only test when both exist.
        guard names.count == 2 else { return }
        let chosen = await SaveTransfer.existingCheckpointFolder(in: "/3ds/Checkpoint/saves", prefix: "0XF8DDB ",
                                                         access: SdCardAccess(root: root))
        #expect(chosen.map { Array($0.unicodeScalars) } == Array(decomposed.unicodeScalars))
    }
}
