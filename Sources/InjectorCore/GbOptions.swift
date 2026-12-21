import Foundation

/// A Game Boy (DMG) palette: four shades from light to dark plus the LCD backdrop, as 5-bit RGB.
public struct GbPalette: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Color0 (lightest) ... Color3 (darkest).
    public let colors: [(r: Int, g: Int, b: Int)]
    public let lcd: (r: Int, g: Int, b: Int)

    public static func == (a: GbPalette, b: GbPalette) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static let presets: [GbPalette] = [
        GbPalette(id: "dmg", name: String(localized: "Klassiek groen (DMG)"),
                  colors: [(23, 31, 4), (19, 29, 5), (11, 17, 8), (9, 9, 9)], lcd: (20, 27, 7)),
        GbPalette(id: "pocket", name: "Game Boy Pocket",
                  colors: [(25, 25, 21), (20, 20, 17), (13, 13, 10), (5, 5, 3)], lcd: (25, 25, 21)),
        GbPalette(id: "light", name: "Game Boy Light",
                  colors: [(0, 31, 22), (0, 24, 18), (0, 16, 13), (0, 9, 8)], lcd: (0, 31, 22)),
        GbPalette(id: "grayscale", name: String(localized: "Grijstinten"),
                  colors: [(31, 31, 31), (21, 21, 21), (11, 11, 11), (0, 0, 0)], lcd: (31, 31, 31)),
        GbPalette(id: "sgb", name: String(localized: "Super Game Boy (bruin)"),
                  colors: [(31, 29, 26), (29, 20, 12), (17, 10, 7), (5, 3, 4)], lcd: (31, 29, 26)),
        GbPalette(id: "kiosk", name: "Pastel",
                  colors: [(31, 31, 26), (25, 21, 29), (15, 14, 23), (6, 5, 11)], lcd: (31, 31, 26)),
    ]
}

/// GB/GBC emulator settings written into the donor's config.ini. nil keeps the donor's value.
public struct GbOptions: Sendable, Equatable {
    public var palette: GbPalette?
    /// Run a GBC game that also supports the original Game Boy in DMG mode, with the palette.
    public var forceDmg = false
    /// The official VC darkening filter.
    public var darkFilter: Bool?
    /// LCD motion blur (ghosting).
    public var motionBlur: Bool?

    public init() {}

    public var changesConfig: Bool { palette != nil || darkFilter != nil || motionBlur != nil }
}

/// Line-based edits of the emulator's config.ini. It is Shift-JIS with Japanese comments, so it
/// is edited as Latin-1 text, which keeps every byte that is not touched.
enum VcConfig {
    static func apply(_ options: GbOptions, to config: [UInt8]) -> [UInt8] {
        var text = String(decoding: config, as: Latin1Codec.self)
        if let palette = options.palette {
            for section in ["DMG_COLOR", "DMG_COLOR_GRAY"] {
                for (i, color) in palette.colors.enumerated() {
                    text = set(&text, section: section, key: "Color\(i)", value: rgb(color))
                }
                text = set(&text, section: section, key: "ColorLCD", value: rgb(palette.lcd))
            }
        }
        for mode in 0..<3 {
            if let dark = options.darkFilter {
                text = set(&text, section: "Mask", key: "DarkEnable\(mode)", value: dark ? "1" : "0")
            }
            if let blur = options.motionBlur {
                text = set(&text, section: "Mask", key: "MotionBEnable\(mode)", value: blur ? "1" : "0")
            }
        }
        return Array(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
    }

    private static func rgb(_ color: (r: Int, g: Int, b: Int)) -> String {
        "c\(color.r),\(color.g),\(color.b)"
    }

    /// Replaces `key = value` inside `[section]`, keeping a trailing comment; adds the key at the
    /// end of the section when it is missing.
    static func set(_ text: inout String, section: String, key: String, value: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var inSection = false
        var lastInSection: Int?
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("[") {
                if inSection { break }
                inSection = trimmed.hasPrefix("[\(section)]")
                if inSection { lastInSection = index }
                continue
            }
            guard inSection else { continue }
            if !trimmed.isEmpty && !trimmed.hasPrefix(";") { lastInSection = index }
            let name = trimmed.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
            guard name == key, let equals = line.firstIndex(of: "=") else { continue }
            let rest = line[line.index(after: equals)...]
            let comment = rest.firstIndex(where: { $0 == ";" || $0 == "\t" }).map { String(rest[$0...]) } ?? ""
            let lineEnd = line.hasSuffix("\r") && !comment.hasSuffix("\r") ? "\r" : ""
            lines[index] = "\(line[..<equals])= \(value)\(comment)\(lineEnd)"
            return lines.joined(separator: "\n")
        }
        if let anchor = lastInSection {
            let crlf = lines[anchor].hasSuffix("\r") ? "\r" : ""
            lines.insert("\(key) = \(value)\(crlf)", at: anchor + 1)
        }
        return lines.joined(separator: "\n")
    }
}

/// Bytes 0x00-0xFF as the scalars U+0000-U+00FF and back, so no byte is lost.
private enum Latin1Codec: Unicode.Encoding {
    typealias CodeUnit = UInt8
    typealias EncodedScalar = CollectionOfOne<UInt8>
    static var encodedReplacementCharacter: EncodedScalar { CollectionOfOne(0x3F) }
    static func decode(_ content: EncodedScalar) -> Unicode.Scalar { Unicode.Scalar(content.first!) }
    static func encode(_ content: Unicode.Scalar) -> EncodedScalar? {
        content.value < 0x100 ? CollectionOfOne(UInt8(content.value)) : nil
    }
    typealias ForwardParser = Parser
    typealias ReverseParser = Parser
    struct Parser: Unicode.Parser {
        typealias Encoding = Latin1Codec
        init() {}
        mutating func parseScalar<I: IteratorProtocol>(from input: inout I) -> Unicode.ParseResult<EncodedScalar>
            where I.Element == UInt8 {
            guard let byte = input.next() else { return .emptyInput }
            return .valid(CollectionOfOne(byte))
        }
    }
}

extension GbRom {
    /// A GBC ROM that also runs on the original Game Boy (CGB flag 0x80) set to DMG mode, with
    /// the header checksum fixed. GBC-only ROMs (0xC0) are left alone.
    static func forcingDmg(_ rom: [UInt8]) -> [UInt8] {
        guard rom.count > 0x14D, rom[0x143] == 0x80 else { return rom }
        var patched = rom
        patched[0x143] = 0x00
        var sum = 0
        for value in patched[0x134..<0x14D] { sum = sum - Int(value) - 1 }
        patched[0x14D] = UInt8(truncatingIfNeeded: sum)
        return patched
    }

    public static func canForceDmg(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = Array((try? handle.read(upToCount: 0x150)) ?? Data())
        return header.count > 0x143 && header[0x143] == 0x80
    }
}

/// IPS patches (the classic "PATCH" ... "EOF" format, with RLE records and the truncate extension).
public enum Ips {
    public static func apply(_ patch: [UInt8], to rom: [UInt8]) throws -> [UInt8] {
        guard patch.starts(withASCII: "PATCH") else { throw InjectorError("Dit is geen IPS-patch.") }
        var output = rom
        var at = 5
        func need(_ count: Int) throws {
            if at + count > patch.count { throw InjectorError("IPS-patch is afgekapt.") }
        }
        while true {
            try need(3)
            if patch.matches(ascii: "EOF", at: at) {
                at += 3
                if at + 3 <= patch.count {  // truncate extension
                    let size = Int(patch[at]) << 16 | Int(patch[at + 1]) << 8 | Int(patch[at + 2])
                    if size < output.count { output.removeSubrange(size...) }
                }
                return output
            }
            let offset = Int(patch[at]) << 16 | Int(patch[at + 1]) << 8 | Int(patch[at + 2])
            at += 3
            try need(2)
            var size = Int(patch[at]) << 8 | Int(patch[at + 1])
            at += 2
            var data: [UInt8]
            if size == 0 {  // RLE
                try need(3)
                size = Int(patch[at]) << 8 | Int(patch[at + 1])
                data = [UInt8](repeating: patch[at + 2], count: size)
                at += 3
            } else {
                try need(size)
                data = Array(patch[at..<(at + size)])
                at += size
            }
            if offset + size > output.count { output += [UInt8](zeros: offset + size - output.count) }
            output.replaceSubrange(offset..<(offset + size), with: data)
        }
    }
}
