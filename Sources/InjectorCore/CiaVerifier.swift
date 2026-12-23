import Foundation

/// Checks a built CIA without the console: the TMD content hash, the NCCH header hashes and the
/// ExeFS file hashes. It catches broken packing, not a wrong emulator or template.
public enum CiaVerifier {
    public struct Report: Sendable {
        public var lines: [String] = []
        public var ok = true

        mutating func check(_ passed: Bool, _ text: String) {
            lines.append((passed ? "OK    " : "FOUT  ") + text)
            if !passed { ok = false }
        }
    }

    /// The unique ID of the title in a CIA, or nil when the file is not a readable CIA. Reads only the
    /// start of the file.
    public static func uniqueId(of url: URL) -> UInt32? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 0x20), start.count == 0x20 else { return nil }
        let header = Array(start)
        guard header.u32(0) == 0x2020 else { return nil }
        // The ticket and TMD follow the certificates; the title ID is at 0x4C after the TMD's signature.
        let offset = align(0x2020, 64) + align(Int(header.u32(0x08)), 64) + align(Int(header.u32(0x0C)), 64)
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: 0x300) else { return nil }
        let tmd = Array(data)
        guard tmd.count >= 4, let signature = signatureSizes[be32(tmd, 0)], tmd.count >= 4 + signature + 0x54 else { return nil }
        return UInt32(truncatingIfNeeded: be64(tmd, 4 + signature + 0x4C) >> 8) & 0xFFFFF
    }

    private static let signatureSizes: [UInt32: Int] = [0x10003: 0x200 + 0x3C, 0x10004: 0x100 + 0x3C, 0x10005: 0x3C + 0x40]

    private static func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 << 8 | UInt32(bytes[offset + $1]) }
    }

    private static func be64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        (0..<8).reduce(0) { $0 << 8 | UInt64(bytes[offset + $1]) }
    }

    public static func verify(_ url: URL) throws -> Report {
        let data = try readFile(url)
        var report = Report()
        guard data.count >= 0x20, data.u32(0) == 0x2020 else { throw InjectorError("Geen CIA-bestand.") }
        let certSize = Int(data.u32(0x08)), ticketSize = Int(data.u32(0x0C)), tmdSize = Int(data.u32(0x10))
        let tmdOffset = align(0x2020, 64) + align(certSize, 64) + align(ticketSize, 64)
        let contentOffset = tmdOffset + align(tmdSize, 64)
        let tmd = data.slice(tmdOffset, tmdOffset + tmdSize)

        guard tmd.count >= 4, let signatureSize = signatureSizes[be32(tmd, 0)] else {
            throw InjectorError("Onbekend TMD-signatuurtype.")
        }
        let header = 4 + signatureSize
        let chunk = header + 0xC4 + 64 * 0x24
        guard tmd.count >= chunk + 48 else { throw InjectorError("De CIA is onvolledig of beschadigd.") }
        let titleId = be64(tmd, header + 0x4C)
        report.lines.append(String(format: "Title ID %016llX", titleId))
        let contentSize = Int(clamping: be64(tmd, chunk + 8))
        let contentHash = Array(tmd[(chunk + 16)..<(chunk + 48)])
        let content = data.slice(contentOffset, contentOffset + min(contentSize, data.count))
        report.check(content.count == contentSize, "content 0 heeft de grootte uit de TMD (\(contentSize) bytes)")
        report.check(content.sha256 == contentHash, "SHA-256 van content 0 klopt met de TMD")

        guard content.count >= Ncch.mediaUnit, content.matches(ascii: "NCCH", at: 0x100) else {
            report.check(false, "content 0 is een onversleutelde NCCH")
            return report
        }
        report.check(content[0x18F] & 0x04 != 0, "NCCH is onversleuteld (NoCrypto)")
        report.check(content.u64(0x118) == titleId, "program ID in de NCCH is gelijk aan de title ID")
        let mediaUnit = Ncch.mediaUnit
        let exheaderSize = Int(content.u32(0x180))
        if exheaderSize > 0 {
            let exheader = content.slice(mediaUnit, mediaUnit + exheaderSize)
            report.check(exheader.sha256 == Array(content[0x160..<0x180]), "exheader-hash")
            let exheaderFull = content.slice(mediaUnit, mediaUnit + Ncch.exheaderFullSize)
            report.check(exheaderFull.count >= 0x208 && exheaderFull.u64(0x200) == titleId, "program ID in de exheader")
        }
        let exefsOffset = Int(content.u32(0x1A0)) * mediaUnit
        let exefsHashed = Int(content.u32(0x1A8)) * mediaUnit
        let exefs = content.slice(exefsOffset, exefsOffset + Int(content.u32(0x1A4)) * mediaUnit)
        report.check(exefs.slice(0, exefsHashed).sha256 == Array(content[0x1C0..<0x1E0]), "ExeFS-superblock-hash")
        guard exefs.count >= mediaUnit else {
            report.check(false, "ExeFS is volledig")
            return report
        }
        for i in 0..<10 {
            let name = asciiText(exefs[(i * 0x10)..<(i * 0x10 + 8)])
            guard !name.isEmpty else { continue }
            let offset = 0x200 + Int(exefs.u32(i * 0x10 + 8)), size = Int(exefs.u32(i * 0x10 + 12))
            let hash = Array(exefs[(0xC0 + (9 - i) * 0x20)..<(0xC0 + (10 - i) * 0x20)])
            report.check(exefs.slice(offset, offset + size).sha256 == hash, "ExeFS \(name) (\(size) bytes)")
        }
        let romFsOffset = Int(content.u32(0x1B0)) * mediaUnit
        if romFsOffset > 0 {
            let romFsHashed = Int(content.u32(0x1B8)) * mediaUnit
            let romFs = content.slice(romFsOffset, romFsOffset + Int(content.u32(0x1B4)) * mediaUnit)
            report.check(romFs.slice(0, romFsHashed).sha256 == Array(content[0x1E0..<0x200]), "RomFS-superblock-hash")
            if romFs.starts(withASCII: "IVFC"), let files = try? RomFs.read(romFs) {
                report.check(true, "RomFS leesbaar: \(files.keys.sorted().joined(separator: ", "))")
                // Not a failure when it differs: a donor's RomFS may come from another packer.
                let rebuilt = (try? RomFs.build(files)) ?? []
                let same = rebuilt == romFs.slice(0, rebuilt.count) && romFs.count - rebuilt.count < mediaUnit
                report.lines.append("INFO  RomFS opnieuw gebouwd: \(same ? "byte-identiek" : "wijkt af") van het origineel")
            } else {
                report.check(false, "RomFS leesbaar")
            }
        }
        return report
    }
}
