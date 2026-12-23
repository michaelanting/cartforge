import CoreGraphics
import Foundation

// 3D banners: a CGFX model taken from a banner the user owns (or YANBF's DS model), with one
// texture repainted with the game's art and, for Nintendo VC banners, the text plate rewritten.

// MARK: - LZ11

enum Lz11 {
    static func decompress(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count >= 4, data[0] == 0x11 else { throw InjectorError("Geen LZ11-data.") }
        let size = Int(data[1]) | Int(data[2]) << 8 | Int(data[3]) << 16
        var out: [UInt8] = []
        out.reserveCapacity(size)
        var p = 4
        func byte() throws -> Int {
            guard p < data.count else { throw InjectorError("LZ11-data is afgekapt.") }
            defer { p += 1 }
            return Int(data[p])
        }
        while out.count < size {
            let flags = try byte()
            for bit in 0..<8 where out.count < size {
                if flags & (0x80 >> bit) == 0 {
                    out.append(UInt8(try byte()))
                    continue
                }
                let b0 = try byte()
                var length: Int, distance: Int
                switch b0 >> 4 {
                case 0:
                    let b1 = try byte(), b2 = try byte()
                    length = ((b0 & 0xF) << 4 | b1 >> 4) + 0x11
                    distance = ((b1 & 0xF) << 8 | b2) + 1
                case 1:
                    let b1 = try byte(), b2 = try byte(), b3 = try byte()
                    length = ((b0 & 0xF) << 12 | b1 << 4 | b2 >> 4) + 0x111
                    distance = ((b2 & 0xF) << 8 | b3) + 1
                default:
                    let b1 = try byte()
                    length = (b0 >> 4) + 1
                    distance = ((b0 & 0xF) << 8 | b1) + 1
                }
                guard distance <= out.count else { throw InjectorError("LZ11-data is ongeldig.") }
                for _ in 0..<length { out.append(out[out.count - distance]) }
            }
        }
        return out
    }
}

// MARK: - CBMD

/// The banner container: LZ11-compressed CGFX models (common + per region) and a CWAV sound.
enum Cbmd {
    static func read(_ banner: [UInt8]) throws -> (cgfx: [UInt8], cwav: [UInt8]?) {
        guard banner.starts(withASCII: "CBMD"), banner.count >= 0x88 else {
            throw InjectorError("Geen 3DS-banner (CBMD).")
        }
        let common = Int(banner.u32(0x08))
        let cwavOffset = Int(banner.u32(0x84))
        let end = cwavOffset > common && cwavOffset <= banner.count ? cwavOffset : banner.count
        guard common > 0, common < end else { throw InjectorError("Geen 3DS-banner (CBMD).") }
        let cgfx = try Lz11.decompress(Array(banner[common..<end]))
        guard cgfx.starts(withASCII: "CGFX") else { throw InjectorError("De banner bevat geen CGFX-model.") }
        let cwav = cwavOffset > 0 && cwavOffset < banner.count ? Array(banner[cwavOffset...]) : nil
        return (cgfx, cwav)
    }
}

// MARK: - CGFX textures

/// 3DS GPU texture formats as CGFX stores them.
public enum TextureFormat: Int, Sendable {
    case rgba8 = 0, rgb8, rgba5551, rgb565, rgba4, la8, hilo8, l8, a8, la4, l4, a4, etc1, etc1a4

    var bitsPerPixel: Int {
        switch self {
        case .rgba8: 32
        case .rgb8: 24
        case .rgba5551, .rgb565, .rgba4, .la8, .hilo8: 16
        case .l8, .a8, .la4, .etc1a4: 8
        case .l4, .a4, .etc1: 4
        }
    }

    var isColor: Bool { ![.la8, .hilo8, .l8, .a8, .la4, .l4, .a4].contains(self) }
}

public struct CgfxTexture: Sendable, Identifiable, Hashable {
    public let name: String
    public let width: Int
    public let height: Int
    public let format: TextureFormat
    public let mipLevels: Int
    let headerOffset: Int
    let dataOffset: Int
    let dataSize: Int
    public var id: String { name }
}

public struct Cgfx: Sendable {
    public private(set) var data: [UInt8]
    public let textures: [CgfxTexture]

    public init(_ data: [UInt8]) throws {
        guard data.starts(withASCII: "CGFX") else { throw InjectorError("Geen CGFX-bestand.") }
        self.data = data
        // Image textures: TXOB objects with type 0x20000011 (3dbrew/SPICA layout).
        var found: [CgfxTexture] = []
        var search = 0
        let magic = Array("TXOB".utf8)
        while let at = data.firstIndex(of: magic, from: search) {
            search = at + 4
            let base = at - 4
            guard base >= 0, base + 0x4C <= data.count, data.u32(base) == 0x2000_0011 else { continue }
            let nameAt = base + 0x0C + Int(data.u32(base + 0x0C))
            guard nameAt < data.count else { continue }
            let nameEnd = data[nameAt...].firstIndex(of: 0) ?? nameAt
            let name = String(decoding: data[nameAt..<nameEnd], as: UTF8.self)
            guard let format = TextureFormat(rawValue: Int(data.u32(base + 0x34))) else { continue }
            let texture = CgfxTexture(name: name, width: Int(data.u32(base + 0x1C)), height: Int(data.u32(base + 0x18)),
                                      format: format, mipLevels: max(1, Int(data.u32(base + 0x28))),
                                      headerOffset: base, dataOffset: base + 0x48 + Int(data.u32(base + 0x48)),
                                      dataSize: Int(data.u32(base + 0x44)))
            // A damaged entry is left out: decoding or encoding it would read outside its data.
            guard texture.dataOffset + texture.dataSize <= data.count,
                  Cgfx.validSize(texture.width), Cgfx.validSize(texture.height),
                  texture.width * texture.height * format.bitsPerPixel / 8 <= texture.dataSize else { continue }
            found.append(texture)
        }
        textures = found
    }

    /// Textures are made of 8x8 tiles; the 3DS's GPU takes at most 1024 pixels a side.
    private static func validSize(_ side: Int) -> Bool { side >= 8 && side <= 1024 && side % 8 == 0 }

    public func texture(named name: String) -> CgfxTexture? { textures.first { $0.name == name } }

    /// The top mip level as RGBA, rows from the top.
    public func decode(_ texture: CgfxTexture) throws -> [UInt8] {
        try TextureCodec.decode(Array(data[texture.dataOffset..<(texture.dataOffset + texture.dataSize)]),
                                width: texture.width, height: texture.height, format: texture.format)
    }

    /// Replaces a texture's pixels (RGBA, rows from the top, the texture's size) in its own format.
    public mutating func replace(_ texture: CgfxTexture, rgba: [UInt8]) throws {
        var encoded: [UInt8] = []
        var level = rgba, width = texture.width, height = texture.height
        for index in 0..<texture.mipLevels {
            if index > 0 {
                level = TextureCodec.halve(level, width: width, height: height)
                width /= 2
                height /= 2
                guard Self.validSize(width), Self.validSize(height) else {
                    throw InjectorError("Textuur \(texture.name) in het 3D-model is beschadigd.")
                }
            }
            encoded += try TextureCodec.encode(level, width: width, height: height, format: texture.format)
        }
        guard encoded.count == texture.dataSize else {
            throw InjectorError("Textuur \(texture.name): \(encoded.count) bytes gemaakt, \(texture.dataSize) verwacht.")
        }
        data.replaceSubrange(texture.dataOffset..<(texture.dataOffset + texture.dataSize), with: encoded)
    }
}

// MARK: - Texture codec

/// 3DS textures: 8x8 tiles in Morton order; ETC1 as 4x4 blocks, four per tile.
enum TextureCodec {
    private static let morton: [Int] = (0..<64).map { index in
        var x = 0, y = 0
        for bit in 0..<3 {
            x |= ((index >> (2 * bit)) & 1) << bit
            y |= ((index >> (2 * bit + 1)) & 1) << bit
        }
        return y * 8 + x
    }

    static func decode(_ data: [UInt8], width: Int, height: Int, format: TextureFormat) throws -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        if format == .etc1 || format == .etc1a4 {
            try Etc1.decode(data, width: width, height: height, alpha: format == .etc1a4, into: &rgba)
            return rgba
        }
        let bpp = format.bitsPerPixel
        var bit = 0
        for tileY in stride(from: 0, to: height, by: 8) {
            for tileX in stride(from: 0, to: width, by: 8) {
                for i in 0..<64 {
                    let x = tileX + morton[i] % 8, y = tileY + morton[i] / 8
                    let byteAt = bit / 8
                    let pixel: [UInt8]
                    switch format {
                    case .rgba8: pixel = [data[byteAt + 3], data[byteAt + 2], data[byteAt + 1], data[byteAt]]
                    case .rgb8: pixel = [data[byteAt + 2], data[byteAt + 1], data[byteAt], 255]
                    case .rgb565:
                        let v = Int(data.u16(byteAt))
                        pixel = [UInt8((v >> 11) * 255 / 31), UInt8((v >> 5 & 0x3F) * 255 / 63), UInt8((v & 0x1F) * 255 / 31), 255]
                    case .rgba5551:
                        let v = Int(data.u16(byteAt))
                        pixel = [UInt8((v >> 11) * 255 / 31), UInt8((v >> 6 & 0x1F) * 255 / 31),
                                 UInt8((v >> 1 & 0x1F) * 255 / 31), v & 1 == 1 ? 255 : 0]
                    case .rgba4:
                        let v = Int(data.u16(byteAt))
                        pixel = [UInt8((v >> 12) * 17), UInt8((v >> 8 & 0xF) * 17), UInt8((v >> 4 & 0xF) * 17), UInt8((v & 0xF) * 17)]
                    case .la8: pixel = [data[byteAt + 1], data[byteAt + 1], data[byteAt + 1], data[byteAt]]
                    case .l8: pixel = [data[byteAt], data[byteAt], data[byteAt], 255]
                    case .a8: pixel = [255, 255, 255, data[byteAt]]
                    case .la4:
                        let l = (data[byteAt] >> 4) * 17
                        pixel = [l, l, l, (data[byteAt] & 0xF) * 17]
                    case .l4, .a4:
                        let nibble = bit % 8 == 0 ? data[byteAt] & 0xF : data[byteAt] >> 4
                        pixel = format == .l4 ? [nibble * 17, nibble * 17, nibble * 17, 255] : [255, 255, 255, nibble * 17]
                    default: throw InjectorError("Textuurformaat \(String(describing: format)) wordt niet ondersteund.")
                    }
                    if x < width && y < height { rgba.replaceSubrange((y * width + x) * 4..<((y * width + x) * 4 + 4), with: pixel) }
                    bit += bpp
                }
            }
        }
        return rgba
    }

    static func encode(_ rgba: [UInt8], width: Int, height: Int, format: TextureFormat) throws -> [UInt8] {
        if format == .etc1 || format == .etc1a4 {
            return Etc1.encode(rgba, width: width, height: height, alpha: format == .etc1a4)
        }
        var out = [UInt8](repeating: 0, count: width * height * format.bitsPerPixel / 8)
        var bit = 0
        func q(_ v: UInt8, _ bits: Int) -> Int { (Int(v) * ((1 << bits) - 1) + 127) / 255 }
        for tileY in stride(from: 0, to: height, by: 8) {
            for tileX in stride(from: 0, to: width, by: 8) {
                for i in 0..<64 {
                    let x = tileX + morton[i] % 8, y = tileY + morton[i] / 8
                    let o = (y * width + x) * 4
                    let r = rgba[o], g = rgba[o + 1], b = rgba[o + 2], a = rgba[o + 3]
                    let l = UInt8((Int(r) * 77 + Int(g) * 150 + Int(b) * 29) >> 8)
                    let at = bit / 8
                    switch format {
                    case .rgba8: out.replaceSubrange(at..<(at + 4), with: [a, b, g, r])
                    case .rgb8: out.replaceSubrange(at..<(at + 3), with: [b, g, r])
                    case .rgb565: out.put16(UInt16(q(r, 5) << 11 | q(g, 6) << 5 | q(b, 5)), at: at)
                    case .rgba5551: out.put16(UInt16(q(r, 5) << 11 | q(g, 5) << 6 | q(b, 5) << 1 | (a >= 128 ? 1 : 0)), at: at)
                    case .rgba4: out.put16(UInt16(q(r, 4) << 12 | q(g, 4) << 8 | q(b, 4) << 4 | q(a, 4)), at: at)
                    case .la8: out.replaceSubrange(at..<(at + 2), with: [a, l])
                    case .l8: out[at] = l
                    case .a8: out[at] = a
                    case .la4: out[at] = UInt8(q(l, 4) << 4 | q(a, 4))
                    case .l4, .a4:
                        let nibble = UInt8(q(format == .l4 ? l : a, 4))
                        out[at] |= bit % 8 == 0 ? nibble : nibble << 4
                    default: throw InjectorError("Textuurformaat \(String(describing: format)) wordt niet ondersteund.")
                    }
                    bit += format.bitsPerPixel
                }
            }
        }
        return out
    }

    /// Box filter to half size for the next mip level.
    static func halve(_ rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let w = max(1, width / 2), h = max(1, height / 2)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<4 {
                    var sum = 0
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                        sum += Int(rgba[((min(y * 2 + dy, height - 1)) * width + min(x * 2 + dx, width - 1)) * 4 + c])
                    }
                    out[(y * w + x) * 4 + c] = UInt8(sum / 4)
                }
            }
        }
        return out
    }
}

// MARK: - ETC1

/// ETC1 (and ETC1A4) as the 3DS stores it: per 8x8 tile four 4x4 blocks (TL, TR, BL, BR), each a
/// little-endian u64, for ETC1A4 preceded by 8 bytes of 4-bit alpha. Pixel indices are column-major.
enum Etc1 {
    private static let tables: [[Int]] = [[2, 8], [5, 17], [9, 29], [13, 42], [18, 60], [24, 80], [33, 106], [47, 183]]

    private static func blocks(width: Int, height: Int) -> [(x: Int, y: Int)] {
        var list: [(Int, Int)] = []
        for tileY in stride(from: 0, to: height, by: 8) {
            for tileX in stride(from: 0, to: width, by: 8) {
                for (bx, by) in [(0, 0), (4, 0), (0, 4), (4, 4)] { list.append((tileX + bx, tileY + by)) }
            }
        }
        return list
    }

    static func decode(_ data: [UInt8], width: Int, height: Int, alpha: Bool, into rgba: inout [UInt8]) throws {
        var p = 0
        for (bx, by) in blocks(width: width, height: height) {
            var alphaBits: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
            if alpha { alphaBits = data.u64(p); p += 8 }
            let block = data.u64(p)
            p += 8
            let flip = block >> 32 & 1 == 1, diff = block >> 33 & 1 == 1
            var base: [[Int]] = [[0, 0, 0], [0, 0, 0]]
            for c in 0..<3 {
                let shift = 59 - c * 8
                if diff {
                    let c5 = Int(block >> UInt64(shift) & 0x1F)
                    var delta = Int(block >> UInt64(shift - 3) & 7)
                    if delta >= 4 { delta -= 8 }
                    base[0][c] = c5 << 3 | c5 >> 2
                    let c52 = (c5 + delta) & 0x1F
                    base[1][c] = c52 << 3 | c52 >> 2
                } else {
                    let a = Int(block >> UInt64(shift + 1) & 0xF), b = Int(block >> UInt64(shift - 3) & 0xF)
                    base[0][c] = a * 17
                    base[1][c] = b * 17
                }
            }
            let table = [Int(block >> 37 & 7), Int(block >> 34 & 7)]
            for x in 0..<4 {
                for y in 0..<4 {
                    let i = x * 4 + y
                    let sub = flip ? (y < 2 ? 0 : 1) : (x < 2 ? 0 : 1)
                    let index = Int(block >> UInt64(i + 16) & 1) << 1 | Int(block >> UInt64(i) & 1)
                    let modifier = [tables[table[sub]][0], tables[table[sub]][1], -tables[table[sub]][0], -tables[table[sub]][1]][index]
                    let px = bx + x, py = by + y
                    guard px < width, py < height else { continue }
                    let o = (py * width + px) * 4
                    for c in 0..<3 { rgba[o + c] = UInt8(clamping: base[sub][c] + modifier) }
                    rgba[o + 3] = alpha ? UInt8((alphaBits >> UInt64(i * 4) & 0xF) * 17) : 255
                }
            }
        }
    }

    static func encode(_ rgba: [UInt8], width: Int, height: Int, alpha: Bool) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(alpha ? width * height : width * height / 2)
        for (bx, by) in blocks(width: width, height: height) {
            var pixels = [[Int]](repeating: [0, 0, 0, 255], count: 16)
            for x in 0..<4 {
                for y in 0..<4 {
                    let px = min(bx + x, width - 1), py = min(by + y, height - 1)
                    let o = (py * width + px) * 4
                    pixels[x * 4 + y] = [Int(rgba[o]), Int(rgba[o + 1]), Int(rgba[o + 2]), Int(rgba[o + 3])]
                }
            }
            if alpha {
                var alphaBits: UInt64 = 0
                for i in 0..<16 { alphaBits |= UInt64((pixels[i][3] * 15 + 127) / 255) << UInt64(i * 4) }
                var bytes = [UInt8](repeating: 0, count: 8)
                bytes.put64(alphaBits, at: 0)
                out += bytes
            }
            var bytes = [UInt8](repeating: 0, count: 8)
            bytes.put64(encodeBlock(pixels), at: 0)
            out += bytes
        }
        return out
    }

    /// Tries both flips in individual and differential mode; keeps the lowest error.
    private static func encodeBlock(_ pixels: [[Int]]) -> UInt64 {
        var best: (error: Int, bits: UInt64) = (.max, 0)
        for flip in [false, true] {
            let subs = (0..<2).map { sub in
                (0..<16).filter { i in flip ? ((i % 4 < 2) == (sub == 0)) : ((i / 4 < 2) == (sub == 0)) }
            }
            let averages = subs.map { members in
                (0..<3).map { c in members.reduce(0) { $0 + pixels[$1][c] } / members.count }
            }
            // Individual: 4 bits per channel per sub-block.
            let individual = averages.map { $0.map { min(15, max(0, ($0 * 15 + 127) / 255)) } }
            if let candidate = try? fit(pixels, subs: subs, bases: individual.map { $0.map { $0 * 17 } }) {
                var bits: UInt64 = 0
                for c in 0..<3 {
                    bits |= UInt64(individual[0][c]) << UInt64(60 - c * 8)
                    bits |= UInt64(individual[1][c]) << UInt64(56 - c * 8)
                }
                bits |= flip ? 1 << 32 : 0
                bits |= candidate.bits
                if candidate.error < best.error { best = (candidate.error, bits) }
            }
            // Differential: 5 bits plus a 3-bit signed delta.
            let five = averages.map { $0.map { min(31, max(0, ($0 * 31 + 127) / 255)) } }
            let deltas = (0..<3).map { five[1][$0] - five[0][$0] }
            if deltas.allSatisfy({ (-4...3).contains($0) }) {
                let bases = five.map { $0.map { $0 << 3 | $0 >> 2 } }
                if let candidate = try? fit(pixels, subs: subs, bases: bases) {
                    var bits: UInt64 = 1 << 33
                    for c in 0..<3 {
                        bits |= UInt64(five[0][c]) << UInt64(59 - c * 8)
                        bits |= UInt64(deltas[c] & 7) << UInt64(56 - c * 8)
                    }
                    bits |= flip ? 1 << 32 : 0
                    bits |= candidate.bits
                    if candidate.error < best.error { best = (candidate.error, bits) }
                }
            }
        }
        return best.bits
    }

    /// Picks the table per sub-block and the modifier per pixel; returns table and index bits.
    private static func fit(_ pixels: [[Int]], subs: [[Int]], bases: [[Int]]) throws -> (error: Int, bits: UInt64) {
        var bits: UInt64 = 0
        var total = 0
        for sub in 0..<2 {
            var bestTable = (error: Int.max, table: 0, indices: [Int: Int]())
            for (t, table) in tables.enumerated() {
                let modifiers = [table[0], table[1], -table[0], -table[1]]
                var error = 0
                var indices: [Int: Int] = [:]
                for i in subs[sub] {
                    var bestIndex = (error: Int.max, index: 0)
                    for (m, modifier) in modifiers.enumerated() {
                        var e = 0
                        for c in 0..<3 {
                            let value = min(255, max(0, bases[sub][c] + modifier))
                            e += (value - pixels[i][c]) * (value - pixels[i][c])
                        }
                        if e < bestIndex.error { bestIndex = (e, m) }
                    }
                    error += bestIndex.error
                    indices[i] = bestIndex.index
                }
                if error < bestTable.error { bestTable = (error, t, indices) }
            }
            total += bestTable.error
            bits |= UInt64(bestTable.table) << UInt64(sub == 0 ? 37 : 34)
            for (i, index) in bestTable.indices {
                bits |= UInt64(index >> 1) << UInt64(i + 16)
                bits |= UInt64(index & 1) << UInt64(i)
            }
        }
        return (total, bits)
    }
}

// MARK: - Banner template

/// A 3D banner model to put a game's art on: from a donor title the user owns, or YANBF's DS model.
public struct BannerTemplate: Sendable {
    public struct Region: Codable, Sendable, Equatable {
        public var texture: String
        /// Pixel rectangle in the texture, from its top-left corner.
        public var x: Int, y: Int, width: Int, height: Int
        /// Cover the rectangle (crop) instead of fitting inside it.
        public var fill: Bool
        /// Make the whole texture transparent first (YANBF's DS model).
        public var clearAll: Bool? = nil
    }

    public struct Config: Codable, Sendable, Equatable {
        public var art: Region
        /// Nintendo VC banners: the plate with the game title.
        public var text: Region?
    }

    public var cgfx: Cgfx
    public var cwav: [UInt8]?
    public var config: Config

    static func directory(for system: GameSystem) -> URL {
        AppPaths.support.appendingPathComponent("templates/banner-\(system.rawValue)", isDirectory: true)
    }

    /// The template for a system: an imported donor with a real 3D model. YANBF's template is only
    /// a flat textured plane, so it is not offered as a 3D banner.
    public static func load(for system: GameSystem) -> BannerTemplate? {
        let folder = directory(for: system)
        if let data = try? readFile(folder.appendingPathComponent("banner.cgfx")),
           let cgfx = try? Cgfx(data),
           let configData = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
           let config = try? JSONDecoder().decode(Config.self, from: configData) {
            return BannerTemplate(cgfx: cgfx, cwav: try? readFile(folder.appendingPathComponent("banner.cwav")), config: config)
        }
        return nil
    }

    public static func isImported(for system: GameSystem) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: system).appendingPathComponent("banner.cgfx").path)
    }

    /// Takes the banner model from a .cia, .cxi/.app or banner.bin and guesses where the art goes.
    public static func importDonor(_ url: URL, for system: GameSystem) throws -> BannerTemplate {
        var data = try readFile(url)
        if !data.starts(withASCII: "CBMD") {
            let parts = try Ncch.parseTitle(url)
            guard let banner = parts.exefsFiles["banner"] else { throw InjectorError("Deze titel heeft geen banner.") }
            data = banner
        }
        let (cgfxData, cwav) = try Cbmd.read(data)
        let cgfx = try Cgfx(cgfxData)
        guard let config = defaultConfig(cgfx) else {
            throw InjectorError("Geen bruikbare kleurtextuur gevonden in dit 3D-model.")
        }
        let template = BannerTemplate(cgfx: cgfx, cwav: cwav, config: config)
        // Try it once before it is stored: a model that cannot be painted would fail every build.
        _ = try template.build(art: nil, title: "CartForge")
        try template.save(for: system)
        return template
    }

    /// Nintendo GB/GBC VC banners: the screen in COMMON1 and the text plate in COMMON2. Others:
    /// the largest color texture, whole.
    static func defaultConfig(_ cgfx: Cgfx) -> Config? {
        if let screen = cgfx.texture(named: "COMMON1"), screen.width == 128, screen.height == 128,
           let plate = cgfx.texture(named: "COMMON2"), plate.width == 256, plate.height == 64 {
            return Config(art: Region(texture: "COMMON1", x: 22, y: 26, width: 84, height: 76, fill: true),
                          text: Region(texture: "COMMON2", x: 112, y: 6, width: 140, height: 52, fill: false))
        }
        guard let largest = cgfx.textures.filter(\.format.isColor).max(by: { $0.width * $0.height < $1.width * $1.height })
        else { return nil }
        return Config(art: Region(texture: largest.name, x: 0, y: 0, width: largest.width, height: largest.height, fill: true),
                      text: nil)
    }

    /// Replaces the whole folder, so nothing of an earlier donor (its sound) stays behind.
    public func save(for system: GameSystem) throws {
        var files = [("banner.cgfx", cgfx.data), ("config.json", Array(try JSONEncoder().encode(config)))]
        if let cwav { files.append(("banner.cwav", cwav)) }
        try replaceFolder(Self.directory(for: system), files: files)
    }

    public static func remove(for system: GameSystem) throws {
        let folder = directory(for: system)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// The art texture as it will look: the donor texture with `art` and `title` painted in.
    public func renderArtTexture(art: CGImage?, title: String, body: ColorRGB? = nil) throws -> CGImage {
        guard let texture = cgfx.texture(named: config.art.texture) else { throw InjectorError("Textuur ontbreekt.") }
        return try Self.image(paint(texture, region: config.art, art: art, title: art == nil ? title : nil, body: body),
                              width: texture.width, height: texture.height)
    }

    /// The colour band at the top of a Virtual Console art texture that the console's shell samples
    /// (Nintendo's GB/GBC banner: rows 0-12 of `COMMON1`, then one row blending into the lens).
    public struct BodyStrip: Sendable, Equatable {
        public var rows: Range<Int>
        /// The row that blends the shell colour into the lens, if any.
        public var blend: Int?
        public var base: ColorRGB
        public var lens: ColorRGB
    }

    /// The shell colour of the donor and where it sits, or nil when this model has no such band.
    public var bodyStrip: BodyStrip? {
        guard config.text != nil, let texture = cgfx.texture(named: config.art.texture),
              let rgba = try? cgfx.decode(texture) else { return nil }
        return Self.findBodyStrip(rgba, width: texture.width, height: texture.height)
    }

    /// The donor's own shell colour; nil when the model cannot be recoloured.
    public var donorBodyColor: ColorRGB? { bodyStrip?.base }

    static func findBodyStrip(_ rgba: [UInt8], width: Int, height: Int) -> BodyStrip? {
        guard width >= 8, height >= 16, rgba.count >= width * height * 4 else { return nil }
        func mode(_ row: Int) -> (color: ColorRGB, share: Double) {
            var counts: [ColorRGB: Int] = [:]
            for x in 0..<width {
                let o = (row * width + x) * 4
                counts[ColorRGB(r: rgba[o], g: rgba[o + 1], b: rgba[o + 2]), default: 0] += 1
            }
            let best = counts.max { $0.value < $1.value }!
            return (best.key, Double(best.value) / Double(width))
        }
        func distance(_ a: ColorRGB, _ b: ColorRGB) -> Int {
            max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)))
        }
        // The band is one flat colour a few rows down; the first rows carry a little shading.
        let probe = mode(4)
        guard probe.share >= 0.9 else { return nil }
        var end = 0
        while end < height / 4, distance(mode(end).color, probe.color) <= 24 { end += 1 }
        guard end >= 5, end < height / 4 else { return nil }
        let lens = mode(end + 1).color
        guard distance(lens, probe.color) > 24 else { return nil }
        return BodyStrip(rows: 0..<end, blend: end, base: probe.color, lens: lens)
    }

    /// Paints the shell band in `color`, keeping the shading and the alpha of every pixel.
    static func recolorBody(_ rgba: inout [UInt8], width: Int, strip: BodyStrip, to color: ColorRGB) {
        let shift = [Int(color.r) - Int(strip.base.r), Int(color.g) - Int(strip.base.g), Int(color.b) - Int(strip.base.b)]
        func apply(_ o: Int, _ amount: Double) {
            for c in 0..<3 {
                rgba[o + c] = UInt8(max(0, min(255, Int(rgba[o + c]) + Int((Double(shift[c]) * amount).rounded()))))
            }
        }
        for row in strip.rows {
            for x in 0..<width { apply((row * width + x) * 4, 1) }
        }
        guard let blend = strip.blend else { return }
        // How far each blended pixel is from the lens colour towards the shell colour.
        let lens = [Double(strip.lens.r), Double(strip.lens.g), Double(strip.lens.b)]
        let span = [Double(strip.base.r) - lens[0], Double(strip.base.g) - lens[1], Double(strip.base.b) - lens[2]]
        let length = span.reduce(0) { $0 + $1 * $1 }
        guard length > 0 else { return }
        for x in 0..<width {
            let o = (blend * width + x) * 4
            let dot = (0..<3).reduce(0.0) { $0 + (Double(rgba[o + $1]) - lens[$1]) * span[$1] }
            apply(o, max(0, min(1, dot / length)))
        }
    }

    /// Every texture of the model as an image, with the art and title painted in like `build`,
    /// for an on-screen preview (no encoding, so it is quick).
    public func previewTextures(art: CGImage?, title: String, year: String? = nil, body: ColorRGB? = nil) throws -> [String: CGImage] {
        var images: [String: CGImage] = [:]
        for texture in cgfx.textures {
            let rgba: [UInt8]
            if texture.name == config.art.texture {
                rgba = try paint(texture, region: config.art, art: art, title: art == nil ? title : nil, body: body)
            } else if let text = config.text, texture.name == text.texture {
                rgba = try paintText(texture, region: text, title: title, year: year)
            } else {
                rgba = try cgfx.decode(texture)
            }
            images[texture.name] = try Self.image(rgba, width: texture.width, height: texture.height)
        }
        return images
    }

    /// The CGFX with the game's art and title.
    public func build(art: CGImage?, title: String, year: String? = nil, body: ColorRGB? = nil) throws -> [UInt8] {
        var model = cgfx
        guard let artTexture = cgfx.texture(named: config.art.texture) else {
            throw InjectorError("Textuur \(config.art.texture) ontbreekt in het 3D-model.")
        }
        try model.replace(artTexture, rgba: paint(artTexture, region: config.art, art: art, title: art == nil ? title : nil,
                                                  body: body))
        if let text = config.text, let plate = cgfx.texture(named: text.texture) {
            try model.replace(plate, rgba: paintText(plate, region: text, title: title, year: year))
        }
        return model.data
    }

    // MARK: Painting

    private func paint(_ texture: CgfxTexture, region: Region, art: CGImage?, title: String?, body: ColorRGB? = nil) throws -> [UInt8] {
        var original = try cgfx.decode(texture)
        if region.clearAll == true { original = [UInt8](repeating: 0, count: original.count) }
        if let body, config.text != nil,
           let strip = Self.findBodyStrip(original, width: texture.width, height: texture.height), strip.base != body {
            Self.recolorBody(&original, width: texture.width, strip: strip, to: body)
        }
        return try Self.draw(original, width: texture.width, height: texture.height) { context in
            // CoreGraphics' origin is bottom-left; regions are top-left.
            let rect = CGRect(x: region.x, y: texture.height - region.y - region.height, width: region.width, height: region.height)
            if let art {
                context.saveGState()
                context.clip(to: rect)
                if region.fill { context.clear(rect) }
                context.interpolationQuality = .high
                let scale = region.fill
                    ? max(rect.width / CGFloat(art.width), rect.height / CGFloat(art.height))
                    : min(rect.width / CGFloat(art.width), rect.height / CGFloat(art.height))
                let size = CGSize(width: CGFloat(art.width) * scale, height: CGFloat(art.height) * scale)
                let x = region.fill ? rect.midX - size.width / 2 : rect.minX
                context.draw(art, in: CGRect(x: x, y: rect.maxY - size.height, width: size.width, height: size.height))
                context.restoreGState()
            } else if let title {
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(rect)
                Art.drawText(title, in: rect.insetBy(dx: 4, dy: 4), size: max(8, rect.height / 6), color: .white,
                                   context: context, centered: true)
            }
        }
    }

    private func paintText(_ texture: CgfxTexture, region: Region, title: String, year: String?) throws -> [UInt8] {
        let original = try cgfx.decode(texture)
        return try Self.draw(original, width: texture.width, height: texture.height) { context in
            let rect = CGRect(x: region.x, y: texture.height - region.y - region.height, width: region.width, height: region.height)
            // Paint over the old text with the plate's own color from just left of the region.
            let sampleX = max(0, region.x - 3)
            for row in region.y..<(region.y + region.height) {
                let o = (row * texture.width + sampleX) * 4
                context.setFillColor(CGColor(srgbRed: CGFloat(original[o]) / 255, green: CGFloat(original[o + 1]) / 255,
                                             blue: CGFloat(original[o + 2]) / 255, alpha: CGFloat(original[o + 3]) / 255))
                context.fill(CGRect(x: rect.minX, y: CGFloat(texture.height - row - 1), width: rect.width, height: 1))
            }
            let text = year.map { "\(title)\n\($0)" } ?? title
            Art.drawText(text, in: rect, size: 13, color: CGColor(gray: 0.12, alpha: 1), context: context, centered: true)
        }
    }

    private static func draw(_ rgba: [UInt8], width: Int, height: Int, _ body: (CGContext) -> Void) throws -> [UInt8] {
        // CoreGraphics wants premultiplied alpha; textures store it straight.
        var pixels = rgba
        for o in stride(from: 0, to: pixels.count, by: 4) where pixels[o + 3] < 255 {
            let a = Int(pixels[o + 3])
            for c in 0..<3 { pixels[o + c] = UInt8(Int(pixels[o + c]) * a / 255) }
        }
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // Bitmap memory is top-down while drawing uses a bottom-left origin; callers convert.
            body(context)
            return true
        }
        guard ok else { throw InjectorError("Kan de textuur niet tekenen.") }
        for o in stride(from: 0, to: pixels.count, by: 4) where pixels[o + 3] < 255 && pixels[o + 3] > 0 {
            let a = Int(pixels[o + 3])
            for c in 0..<3 { pixels[o + c] = UInt8(min(255, Int(pixels[o + c]) * 255 / a)) }
        }
        return pixels
    }

    public static func image(_ rgba: [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw InjectorError("Kan textuur niet tonen.") }
        return image
    }
}
