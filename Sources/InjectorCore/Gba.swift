import Foundation

/// AGB_FIRM save chip IDs (footer 0x08). Port of ciaGoober's SaveType.cs (MIT).
public enum GbaSaveType: Int, CaseIterable, Identifiable, Sendable {
    case eeprom8K = 0x0
    case eeprom8KLargeRom = 0x1
    case eeprom64K = 0x2
    case eeprom64KLargeRom = 0x3
    case flash512AtmelRtc = 0x4
    case flash512Atmel = 0x5
    case flash512SstRtc = 0x6
    case flash512Sst = 0x7
    case flash512PanasonicRtc = 0x8
    case flash512Panasonic = 0x9
    case flash1MMacronixRtc = 0xA
    case flash1MMacronix = 0xB
    case flash1MSanyoRtc = 0xC
    case flash1MSanyo = 0xD
    case sram256K = 0xE
    case none = 0xF

    public var id: Int { rawValue }

    public var label: String {
        [
            "EEPROM 4 Kbit", "EEPROM 4 Kbit (ROM > 16 MiB)", "EEPROM 64 Kbit",
            "EEPROM 64 Kbit (ROM > 16 MiB)", "Flash 512 Kbit Atmel + RTC", "Flash 512 Kbit Atmel",
            "Flash 512 Kbit SST + RTC", "Flash 512 Kbit SST", "Flash 512 Kbit Panasonic + RTC",
            "Flash 512 Kbit Panasonic", "Flash 1 Mbit Macronix + RTC", "Flash 1 Mbit Macronix",
            "Flash 1 Mbit Sanyo + RTC", "Flash 1 Mbit Sanyo", "SRAM/FRAM 256 Kbit", String(localized: "Geen save"),
        ][rawValue]
    }

    /// Emulated save chip sizes, matching libn3ds' sizeShiftLut.
    var saveBytes: Int {
        [0x200, 0x200, 0x2000, 0x2000, 0x10000, 0x10000, 0x10000, 0x10000, 0x10000, 0x10000,
         0x20000, 0x20000, 0x20000, 0x20000, 0x8000, 0][rawValue]
    }

    /// ExtHeader/TMD SaveDataSize: NATIVE_FIRM keeps two slots of AGBSAVE header (0x200) + save
    /// and drops the save if the file has any other size.
    var sdSaveSize: Int { max(0x30000, 2 * (0x200 + saveBytes)) }

    var usesLargeTiming: Bool {
        [.eeprom64K, .eeprom64KLargeRom, .flash1MMacronixRtc, .flash1MMacronix, .flash1MSanyoRtc,
         .flash1MSanyo].contains(self)
    }

    /// Detects the save chip from SDK library strings in the ROM (e.g. "FLASH1M_V103").
    public static func detect(_ rom: [UInt8]) -> GbaSaveType {
        // Homebrew overrides keyed by the first game code character (open_agb_firm conventions).
        let overrides: [UInt8: GbaSaveType] = [
            UInt8(ascii: "1"): .eeprom64K, UInt8(ascii: "2"): .sram256K,
            UInt8(ascii: "3"): .flash512PanasonicRtc, UInt8(ascii: "4"): .flash1MMacronixRtc,
            UInt8(ascii: "F"): .eeprom8K, UInt8(ascii: "S"): .sram256K,
        ]
        if rom.count > 0xB0 {
            let code = rom[0xAC..<0xB0].prefix { $0 != 0 }
            if let first = code.first(where: { $0 > 0x20 }), let save = overrides[first] {
                return adjust(save, romLength: rom.count)
            }
        }
        guard let (kind, version) = findSdkKind(rom) else { return .none }
        let hasRtc = rom.firstIndex(of: Array("SIIRTC_V".utf8)) != nil
        let save: GbaSaveType
        switch kind {
        case "EEPROM": save = version == "121" || version == "124" ? .eeprom64K : .eeprom8K
        case "SRAM", "SRAM_F": save = .sram256K
        case "FLASH1M": save = hasRtc ? .flash1MMacronixRtc : .flash1MMacronix
        default: save = hasRtc ? .flash512PanasonicRtc : .flash512Panasonic
        }
        return adjust(save, romLength: rom.count)
    }

    /// SDK kinds; none contains 'V' or is a suffix of another, so the first valid "_V" wins.
    private static let sdkKinds = ["EEPROM", "SRAM_F", "SRAM", "FLASH1M", "FLASH512", "FLASH"]

    private static func findSdkKind(_ rom: [UInt8]) -> (String, String)? {
        let marker = Array("_V".utf8)
        var from = 0
        while let at = rom.firstIndex(of: marker, from: from) {
            from = at + 1
            guard at + 5 <= rom.count,
                  (at + 2..<at + 5).allSatisfy({ (0x30...0x39).contains(rom[$0]) }) else { continue }
            for kind in sdkKinds where rom.matches(ascii: kind, at: at - kind.utf8.count) {
                return (kind, String(decoding: rom[(at + 2)..<(at + 5)], as: UTF8.self))
            }
        }
        return nil
    }

    /// EEPROM is addressed differently on carts with more than 16 MiB of ROM.
    private static func adjust(_ save: GbaSaveType, romLength: Int) -> GbaSaveType {
        guard romLength > 0x100_0000, save == .eeprom8K || save == .eeprom64K else { return save }
        return GbaSaveType(rawValue: save.rawValue + 1)!
    }
}

public enum GbaScreen: String, CaseIterable, Identifiable, Sendable {
    case vc, bright, corrected
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .vc: String(localized: "Officieel VC (70% helderheid)")
        case .bright: String(localized: "Helder (100%)")
        case .corrected: String(localized: "Kleurgecorrigeerd")
        }
    }
}

/// Ghosting presets; the footer takes any value 0-254, or 255 for none.
public enum GbaGhosting: String, CaseIterable, Identifiable, Sendable {
    case off, light, `default`, strong
    public var id: String { rawValue }
    public var value: UInt8 { UInt8(blend) }
    var blend: UInt32 {
        switch self {
        case .off: 0xFF
        case .light: 0xC0
        case .default: 0x80
        case .strong: 0x40
        }
    }
    public var label: String {
        switch self {
        case .off: String(localized: "Uit")
        case .light: String(localized: "Licht")
        case .default: String(localized: "Standaard")
        case .strong: String(localized: "Sterk")
        }
    }
}

/// ExeFS .code for AGB_FIRM: the ROM padded to 16 bytes, then a 0x360-byte footer.
/// Port of ciaGoober's GbaFooter.cs (MIT); layout from 3dbrew "3DS Virtual Console".
enum GbaFooter {
    static let maxRomSize = 32 * 1024 * 1024
    static let footerSize = 0x360
    static let metadataSize = 0x324
    private static let minRomSize = 0xC0
    private static let lutOffset = 0x24
    private static let descriptorsOffset = 0x330
    private static let caaOffset = 0x350
    // Emulated save chip timings: flash chip erase, sector erase, program, EEPROM write cycles.
    private static let timing512K4K: [UInt32] = [0x27C886, 0x8CE35, 0x184, 0x31170]
    private static let timing1M64K: [UInt32] = [0x17D43E, 0x26206, 0x86, 0x2DD13]

    static func headerValid(_ rom: [UInt8]) -> Bool {
        guard rom.count > 0xBD else { return false }
        let sum = rom[0xA0..<0xBD].reduce(0) { $0 + Int($1) }
        return rom[0xB2] == 0x96 && Int(rom[0xBD]) == ((-sum - 0x19) & 0xFF)
    }

    static func checkRomSize(_ length: Int) throws {
        if length < minRomSize { throw InjectorError("Bestand is te klein voor een GBA-ROM.") }
        if length > maxRomSize { throw InjectorError("GBA-ROMs mogen maximaal 32 MiB zijn.") }
    }

    static func buildCode(rom: [UInt8], saveType: GbaSaveType, screen: GbaScreen,
                          ghosting: UInt8) throws -> [UInt8] {
        try checkRomSize(rom.count)
        let romSize = (rom.count + 0xF) & ~0xF
        var code = rom + [UInt8](zeros: romSize - rom.count + footerSize)
        let footer = romSize
        code.putWords([0, UInt32(romSize), UInt32(saveType.rawValue), 0xFFFF], at: footer)
        code.putWords(saveType.usesLargeTiming ? timing1M64K : timing512K4K, at: footer + 0x10)
        code.putWords([UInt32(ghosting)], at: footer + 0x20)
        // RGB-interleaved output LUT. Plain presets scale like official titles; "corrected"
        // maps input gamma 2.2 to output gamma 1.54 (agb_edit's default).
        let brightness = screen == .vc ? 0.7 : 1.0
        let scale = Int((brightness * 1000).rounded(.toNearestOrEven))
        for i in 0..<256 {
            let value: UInt8 = screen == .corrected
                ? UInt8((255 * brightness * pow(Double(i) / 255, 2.2 / 1.54)).rounded(.toNearestOrEven))
                : UInt8(i * scale / 1000)
            for c in 0..<3 { code[footer + lutOffset + i * 3 + c] = value }
        }
        code.putWords([0, 0, UInt32(romSize), 0], at: footer + descriptorsOffset)
        code.putWords([1, UInt32(romSize), UInt32(metadataSize), 0], at: footer + descriptorsOffset + 0x10)
        code.put(Array(".CAA".utf8), at: footer + caaOffset)
        code.putWords([1, UInt32(romSize + descriptorsOffset), 2 << 4], at: footer + caaOffset + 4)
        return code
    }
}
