import Foundation

public enum GameSystem: String, CaseIterable, Identifiable, Sendable {
    case gb, gba, nds

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .gb: "Game Boy / Color"
        case .gba: "Game Boy Advance"
        case .nds: "Nintendo DS"
        }
    }

    public static func from(fileExtension ext: String) -> GameSystem? {
        switch ext.lowercased() {
        case "gb", "gbc", "cgb", "sgb": .gb
        case "gba", "agb": .gba
        case "nds", "dsi", "srl": .nds
        default: nil
        }
    }
}

/// What the app shows and prefills for a ROM.
public struct RomInfo: Sendable {
    public let url: URL
    public let system: GameSystem
    /// Four-character game code, used in the product code CTR-H-XXXX.
    public let gameCode: String
    /// Short title, long title, publisher.
    public let titleLines: [String]
    public let internalTitle: String
    /// DS: the banner's own lines, e.g. ["Pokémon", "Black Version 2", "Nintendo"].
    public var bannerLines: [String] = []

    /// A Game Boy Color game (for the cartridge color); false for other systems.
    public var isColor: Bool { system == .gb && gameCode != "DMGH" }

    public static func read(_ url: URL) throws -> RomInfo {
        guard let system = GameSystem.from(fileExtension: url.pathExtension) else {
            throw InjectorError("Onbekend ROM-type: .\(url.pathExtension). Gebruik .gb, .gbc, .gba of .nds.")
        }
        switch system {
        case .gb: return try GbRom.info(url)
        case .gba: return try GbaRom.info(url)
        case .nds: return try NdsRom.info(url)
        }
    }

    /// The file name without extension, tidied: "Game (USA) [!]" becomes "Game".
    public static func displayName(_ url: URL, fallback: String) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        name = name.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? fallback : name
    }
}

/// Reads at most `count` bytes from the start of a file.
private func readPrefix(_ url: URL, count: Int) throws -> [UInt8] {
    try readRange(url, offset: 0, count: count)
}

private func readRange(_ url: URL, offset: Int, count: Int) throws -> [UInt8] {
    guard let handle = try? FileHandle(forReadingFrom: url) else {
        throw InjectorError("Kan \(url.lastPathComponent) niet openen.")
    }
    defer { try? handle.close() }
    do {
        try handle.seek(toOffset: UInt64(offset))
        return Array(try handle.read(upToCount: count) ?? Data())
    } catch {
        throw InjectorError("Kan \(url.lastPathComponent) niet lezen: \(error.localizedDescription)")
    }
}

/// Game Boy and Game Boy Color cartridge header (Pan Docs "The Cartridge Header").
public enum GbRom {
    static let minRomSize = 0x150
    static let maxRomSize = 8 * 1024 * 1024
    private static let ramBytes = [0, 0x800, 0x2000, 0x8000, 0x20000, 0x10000]

    static func info(_ url: URL) throws -> RomInfo {
        let header = try readPrefix(url, count: minRomSize)
        guard header.count == minRomSize else {
            throw InjectorError("Bestand is te klein voor een Game Boy-ROM.")
        }
        let color = isColor(header)
        // Later Color carts end the title with a four-character game code.
        let code = asciiText(header[0x13F..<0x143])
        let hasCode = color && code.range(of: "^[A-Z0-9]{4}$", options: .regularExpression) != nil
        let title = asciiText(header[0x134..<(0x134 + (hasCode ? 11 : color ? 15 : 16))])
        let systemName = color ? "Game Boy Color" : "Game Boy"
        let name = RomInfo.displayName(url, fallback: title)
        return RomInfo(url: url, system: .gb, gameCode: hasCode ? code : color ? "CGBH" : "DMGH",
                       titleLines: [name, name, systemName], internalTitle: title)
    }

    /// CGB flag 0x80 (also runs on a Game Boy) or 0xC0 (Color only).
    static func isColor(_ rom: [UInt8]) -> Bool { rom.count > 0x143 && rom[0x143] & 0x80 != 0 }

    static func headerValid(_ rom: [UInt8]) -> Bool {
        guard rom.count > 0x14D else { return false }
        var sum = 0
        for value in rom[0x134..<0x14D] { sum = sum - Int(value) - 1 }
        return rom[0x14D] == UInt8(truncatingIfNeeded: sum)
    }

    /// Battery or work RAM the cartridge declares, in bytes (MBC2 reports 0 but holds 512).
    static func ramSize(_ rom: [UInt8]) -> Int {
        guard rom.count > 0x149 else { return 0 }
        if rom[0x147] == 0x05 || rom[0x147] == 0x06 { return 0x200 }
        return Int(rom[0x149]) < ramBytes.count ? ramBytes[Int(rom[0x149])] : 0
    }

    static func checkRomSize(_ length: Int) throws {
        if length < minRomSize { throw InjectorError("Bestand is te klein voor een Game Boy-ROM.") }
        if length > maxRomSize { throw InjectorError("Game Boy-ROMs mogen maximaal 8 MiB zijn.") }
    }
}

enum GbaRom {
    static func info(_ url: URL) throws -> RomInfo {
        let header = try readPrefix(url, count: 0xC0)
        guard header.count == 0xC0 else { throw InjectorError("Bestand is te klein voor een GBA-ROM.") }
        let title = asciiText(header[0xA0..<0xAC])
        var code = asciiText(header[0xAC..<0xB0])
        if code.range(of: "^[A-Z0-9]{4}$", options: .regularExpression) == nil { code = "AGBH" }
        let name = RomInfo.displayName(url, fallback: title)
        return RomInfo(url: url, system: .gba, gameCode: code, titleLines: [name, name, "Game Boy Advance"],
                       internalTitle: title)
    }
}

/// Nintendo DS header and banner (GBATEK "DS Cartridge Header" and "DS Cartridge Icon/Title").
public enum NdsRom {
    private static let bannerV1Size = 0x840
    private static let bannerMaxSize = 0xA40
    // Banner title slots: jpn, eng, fra, ger, ita, spa, chn, kor.
    static let languages: [(key: String, slot: Int)] = [
        ("eng", 1), ("jpn", 0), ("fra", 2), ("ger", 3), ("ita", 4), ("spa", 5), ("chn", 6), ("kor", 7),
    ]

    private static func header(_ url: URL) throws -> [UInt8] {
        let header = try readPrefix(url, count: 0x6C)
        guard header.count == 0x6C else { throw InjectorError("NDS-header is afgekapt.") }
        return header
    }

    static func info(_ url: URL) throws -> RomInfo {
        let header = try header(url)
        let internalTitle = asciiText(header[0..<12])
        let code = asciiText(header[0x0C..<0x10])
        guard code.utf8.count == 4 else { throw InjectorError("NDS-gamecode is ongeldig.") }
        let titles = try languageTitles(url)
        let lines = languages.lazy.compactMap { titles[$0.key] ?? nil }.first
        let titleLines: [String]
        if let lines, lines.count >= 2 {
            let title = lines.dropLast().joined(separator: " ")
            titleLines = [title, title, lines.last!]
        } else {
            titleLines = [internalTitle, internalTitle, ""]
        }
        var info = RomInfo(url: url, system: .nds, gameCode: code, titleLines: titleLines,
                           internalTitle: internalTitle)
        info.bannerLines = lines ?? []
        return info
    }

    /// Banner titles per language; nil marks a missing or single-line title.
    static func languageTitles(_ url: URL) throws -> [String: [String]?] {
        let header = try header(url)
        let bannerOffset = Int(header.u32(0x68))
        guard bannerOffset != 0 else { return [:] }
        let banner = try readRange(url, offset: bannerOffset, count: bannerMaxSize)
        guard banner.count >= bannerV1Size else { throw InjectorError("NDS-banner is afgekapt.") }
        let version = Int(banner.u16(0)) & 3
        var languageCount = version == 2 ? 7 : version == 3 ? 8 : 6
        if version >= 2 && !crcMatches(banner, crcOffset: 0x4, end: 0x940) {
            languageCount = 6
        } else if version == 3 && !crcMatches(banner, crcOffset: 0x6, end: 0xA40) {
            languageCount = 7
        }
        var titles: [String: [String]?] = [:]
        for (key, slot) in languages where slot < languageCount {
            let start = 0x240 + 0x100 * slot
            let units = stride(from: start, to: start + 0x100, by: 2).map { banner.u16($0) }
            let text = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
            let lines = text.components(separatedBy: "\n")
            titles[key] = lines.count == 1 ? nil : lines
        }
        return titles
    }

    /// The ROM's 32x32 banner icon as RGBA; palette index 0 is transparent.
    public static func icon(_ url: URL) throws -> [UInt8] {
        let header = try header(url)
        let bannerOffset = Int(header.u32(0x68))
        guard bannerOffset != 0 else { throw InjectorError("Deze NDS-ROM heeft geen banner.") }
        let icon = try readRange(url, offset: bannerOffset + 0x20, count: 0x220)
        guard icon.count == 0x220 else { throw InjectorError("NDS-icoon is afgekapt.") }
        func expand(_ color: Int) -> UInt8 { UInt8(((color & 0x1F) * 255 + 15) / 31) }
        var palette = [UInt8](zeros: 64)
        for i in 0..<16 {
            let color = Int(icon.u16(0x200 + i * 2))
            palette[i * 4] = expand(color)
            palette[i * 4 + 1] = expand(color >> 5)
            palette[i * 4 + 2] = expand(color >> 10)
            palette[i * 4 + 3] = i == 0 ? 0 : 255
        }
        // 4x4 tiles of 8x8 4bpp pixels, low nibble first.
        var pixels = [UInt8](zeros: 32 * 32 * 4)
        for i in 0..<0x200 {
            let tile = i >> 5, tileX = tile & 3, tileY = tile >> 2, y = (i >> 2) & 7, x = (i & 3) * 2
            let index = ((tileY * 8 + y) * 32 + tileX * 8 + x) * 4
            let low = Int(icon[i] & 0xF) * 4, high = Int(icon[i] >> 4) * 4
            pixels.put(Array(palette[low..<(low + 4)]), at: index)
            pixels.put(Array(palette[high..<(high + 4)]), at: index + 4)
        }
        return pixels
    }

    private static func crcMatches(_ banner: [UInt8], crcOffset: Int, end: Int) -> Bool {
        banner.count >= end && banner.u16(crcOffset) == crc16(banner[0x20..<end])
    }

    /// CRC-16/MODBUS as used by the DS banner.
    static func crc16<C: Collection>(_ data: C) -> UInt16 where C.Element == UInt8 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1 }
        }
        return crc
    }
}
