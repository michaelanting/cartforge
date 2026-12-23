import Foundation

/// The parts of a decrypted NCCH (CXI) needed to reuse it as a template.
struct NcchParts {
    var titleId: UInt64
    var productCode: String
    var exheader: [UInt8]
    var exefsFiles: [String: [UInt8]]
    var logoRegion: [UInt8]
    var romFs: [UInt8]
}

/// Unencrypted NCCH (CXI) and ExeFS packing, and the parsing needed to pull a template out of a
/// decrypted donor title (3dbrew: NCCH, ExeFS, CIA). Port of ciaGoober's Ncch.cs (MIT).
enum Ncch {
    static let mediaUnit = 0x200
    static let exheaderSize = 0x400
    static let exheaderFullSize = 0x800
    private static let romFsAlign = 0x1000
    private static let platformCtr: UInt8 = 0x01
    private static let contentExecutableData: UInt8 = 0x03
    private static let flagNoCrypto: UInt8 = 0x04

    /// A 0x200-byte header of (name, offset, size) entries and SHA-256 hashes, then 0x200-aligned
    /// files. Hashes are stored in reverse order: the first file's hash comes last.
    static func buildExefs(_ files: [(name: String, data: [UInt8])]) throws -> [UInt8] {
        guard files.count <= 10 else { throw InjectorError("ExeFS kan maximaal 10 bestanden bevatten.") }
        var header = [UInt8](zeros: mediaUnit)
        var body: [UInt8] = []
        for (i, file) in files.enumerated() {
            let rawName = Array(file.name.utf8)
            guard rawName.count <= 8 else { throw InjectorError("ExeFS-naam te lang: \(file.name)") }
            header.put(rawName, at: i * 0x10)
            header.put32(UInt32(body.count), at: i * 0x10 + 8)
            header.put32(UInt32(file.data.count), at: i * 0x10 + 12)
            header.put(file.data.sha256, at: 0xC0 + (9 - i) * 0x20)
            body += file.data
            body += [UInt8](zeros: pad(file.data.count, to: mediaUnit))
        }
        return header + body
    }

    /// Changes only the system control info and ARM11 local caps; the access descriptor
    /// (0x400-0x800) is signed and stays untouched.
    static func patchExheader(_ exheader: [UInt8], titleId: UInt64, appTitle: String,
                              saveDataSize: UInt64) throws -> [UInt8] {
        guard exheader.count == exheaderFullSize else {
            throw InjectorError("De exheader van de template moet 0x800 bytes zijn.")
        }
        var patched = exheader
        patched.replaceSubrange(0..<8, with: [UInt8](zeros: 8))
        patched.put(Array(Array(appTitle.utf8).prefix(8)), at: 0)
        patched.put64(saveDataSize, at: 0x1C0)
        patched.put64(titleId, at: 0x1C8)  // jump ID
        patched.put64(titleId, at: 0x200)  // program ID
        return patched
    }

    /// Unencrypted CXI with every header hash filled in.
    static func buildNcch(titleId: UInt64, productCode: String, exheader: [UInt8],
                          exefs: [UInt8], romFs: [UInt8]) throws -> [UInt8] {
        let code = Array(productCode.utf8)
        guard code.count <= 0x10, productCode.allSatisfy(\.isASCII) else {
            throw InjectorError("Productcode mag maximaal 16 ASCII-tekens zijn.")
        }
        let exefsOffset = mediaUnit + exheaderFullSize
        let exefsSize = exefs.count + pad(exefs.count, to: mediaUnit)
        let romFsOffset = romFs.isEmpty ? 0 : align(exefsOffset + exefsSize, romFsAlign)
        let romFsSize = romFs.count + pad(romFs.count, to: mediaUnit)
        let total = romFs.isEmpty ? exefsOffset + exefsSize : romFsOffset + romFsSize

        var ncch = [UInt8](zeros: total)
        ncch.put(Array("NCCH".utf8), at: 0x100)
        ncch.put32(UInt32(total / mediaUnit), at: 0x104)
        ncch.put64(titleId, at: 0x108)  // partition ID
        ncch.put(Array("01".utf8), at: 0x110)  // maker code
        ncch.put16(2, at: 0x112)  // NCCH version
        ncch.put64(titleId, at: 0x118)  // program ID
        ncch.put(code, at: 0x150)
        ncch.put(Array(exheader[0..<exheaderSize]).sha256, at: 0x160)
        ncch.put32(UInt32(exheaderSize), at: 0x180)
        ncch[0x18C] = platformCtr
        ncch[0x18D] = contentExecutableData
        ncch[0x18F] = flagNoCrypto
        ncch.putWords([UInt32(exefsOffset / mediaUnit), UInt32(exefsSize / mediaUnit), 1], at: 0x1A0)
        ncch.put(exheader, at: mediaUnit)
        ncch.put(exefs, at: exefsOffset)
        ncch.put(Array(ncch[exefsOffset..<(exefsOffset + mediaUnit)]).sha256, at: 0x1C0)
        if !romFs.isEmpty {
            ncch.put(romFs, at: romFsOffset)
            // The header hash covers the IVFC header and master hash.
            let masterSize = romFs.starts(withASCII: "IVFC") ? Int(romFs.u32(0x08)) : 0
            let hashRegion = align(0x60 + masterSize, mediaUnit)
            ncch.putWords([UInt32(romFsOffset / mediaUnit), UInt32(romFsSize / mediaUnit),
                           UInt32(hashRegion / mediaUnit)], at: 0x1B0)
            let hashed = min(hashRegion, romFsSize)
            ncch.put(Array(ncch[romFsOffset..<(romFsOffset + hashed)]).sha256, at: 0x1E0)
        }
        return ncch
    }

    static func parse(_ data: [UInt8]) throws -> NcchParts {
        guard data.count >= mediaUnit, data.matches(ascii: "NCCH", at: 0x100) else {
            throw InjectorError("Geen NCCH-bestand (of nog versleuteld).")
        }
        guard data[0x18F] & flagNoCrypto != 0 else {
            throw InjectorError("Deze NCCH is versleuteld. Ontsleutel hem eerst, bijvoorbeeld met GodMode9.")
        }
        func region(_ field: Int) throws -> [UInt8] {
            let offset = Int(data.u32(field)), size = Int(data.u32(field + 4))
            guard size > 0 else { return [] }
            // Sizes are in media units; only the padding of the last one may be missing.
            guard (offset + size) * mediaUnit - data.count < mediaUnit else {
                throw InjectorError("Het bestand is onvolledig (afgekapt).")
            }
            return data.slice(offset * mediaUnit, (offset + size) * mediaUnit)
        }
        let exheader = data.u32(0x180) != 0 ? data.slice(mediaUnit, mediaUnit + exheaderFullSize) : []
        let exefs = try region(0x1A0)
        var files: [String: [UInt8]] = [:]
        if exefs.count >= mediaUnit {
            for i in 0..<10 {
                let name = asciiText(exefs[(i * 0x10)..<(i * 0x10 + 8)])
                let offset = Int(exefs.u32(i * 0x10 + 8)), size = Int(exefs.u32(i * 0x10 + 12))
                if !name.isEmpty { files[name] = exefs.slice(0x200 + offset, 0x200 + offset + size) }
            }
        }
        return NcchParts(titleId: data.u64(0x118), productCode: asciiText(data[0x150..<0x160]),
                         exheader: exheader, exefsFiles: files, logoRegion: try region(0x198),
                         romFs: try region(0x1B0))
    }

    /// A decrypted donor title: a .cia, or a .cxi/.app that is the NCCH itself.
    static func parseTitle(_ url: URL) throws -> NcchParts {
        let data = try readFile(url)
        do {
            let isNcch = data.count >= 0x104 && data.matches(ascii: "NCCH", at: 0x100)
            return try parse(isNcch ? data : firstCiaContent(data))
        } catch let error as InjectorError {
            throw InjectorError("\(error.message) Bouw hem opnieuw in GodMode9: Title manager → de game → Build CIA (standard).")
        }
    }

    /// The first content (the CXI) of a CIA whose contents are not encrypted.
    static func firstCiaContent(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count >= 0x20, data.u32(0) == 0x2020 else { throw InjectorError("Geen CIA-bestand.") }
        var offset = 0
        for field in [0, 8, 12, 16] { offset += align(Int(data.u32(field)), 64) }
        let contentSize = Int(min(data.u64(0x18), UInt64(data.count)))
        let content = data.slice(offset, offset + contentSize)
        guard content.matches(ascii: "NCCH", at: 0x100) else {
            throw InjectorError("De inhoud van de CIA is versleuteld. Gebruik een ontsleutelde CIA (GodMode9: Build CIA (standard)).")
        }
        guard content.count >= 0x108 else { throw InjectorError("De CIA is beschadigd.") }
        return content.slice(0, Int(content.u32(0x104)) * mediaUnit)
    }

    /// Title ID of a homebrew application with this unique ID.
    static func titleId(uniqueId: UInt32) -> UInt64 {
        0x0004_0000_0000_0000 | UInt64(uniqueId) << 8
    }
}
