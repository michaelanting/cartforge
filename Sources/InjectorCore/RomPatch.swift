import Foundation

/// ROM patches: IPS, BPS and UPS, recognized by their header. BPS and UPS carry checksums, so a
/// patch for another ROM version is refused instead of producing a broken game.
public enum RomPatch {
    public static let fileExtensions = ["ips", "bps", "ups"]

    public static func apply(_ patch: [UInt8], to rom: [UInt8]) throws -> [UInt8] {
        if patch.starts(withASCII: "PATCH") { return try Ips.apply(patch, to: rom) }
        if patch.starts(withASCII: "BPS1") { return try Bps.apply(patch, to: rom) }
        if patch.starts(withASCII: "UPS1") { return try Ups.apply(patch, to: rom) }
        throw InjectorError("Onbekend patchformaat. Gebruik een .ips-, .bps- of .ups-bestand.")
    }

    /// Largest ROM a patch may produce. No handheld ROM comes near; a corrupt size field does.
    static let maxSize = 1 << 30

    /// The variable-length numbers of BPS and UPS. A corrupt patch can encode numbers too large for
    /// an Int; those are refused instead of overflowing.
    static func number(_ data: [UInt8], _ at: inout Int) throws -> Int {
        var value = 0, shift = 1
        while true {
            guard at < data.count else { throw InjectorError("Patch is afgekapt.") }
            guard shift <= 1 << 35 else { throw InjectorError("Het patchbestand is beschadigd (ongeldig getal).") }
            let byte = Int(data[at])
            at += 1
            value += (byte & 0x7F) * shift
            if byte & 0x80 != 0 { return value }
            shift <<= 7
            value += shift
        }
    }

    /// Checks the trailing source/target/patch CRC-32s shared by BPS and UPS.
    static func checkFooter(_ patch: [UInt8], source: [UInt8], target: [UInt8]) throws {
        let end = patch.count
        guard end >= 12 else { throw InjectorError("Patch is afgekapt.") }
        guard Crc32.of(Array(patch[..<(end - 4)])) == patch.u32(end - 4) else {
            throw InjectorError("Het patchbestand is beschadigd (checksum klopt niet).")
        }
        guard Crc32.of(source) == patch.u32(end - 12) else {
            throw InjectorError("Deze patch hoort bij een andere versie van de ROM (checksum van de ROM klopt niet).")
        }
        guard Crc32.of(target) == patch.u32(end - 8) else {
            throw InjectorError("De gepatchte ROM klopt niet met de patch (checksum van het resultaat).")
        }
    }
}

enum Bps {
    static func apply(_ patch: [UInt8], to source: [UInt8]) throws -> [UInt8] {
        var at = 4
        let sourceSize = try RomPatch.number(patch, &at)
        let targetSize = try RomPatch.number(patch, &at)
        let metadataSize = try RomPatch.number(patch, &at)
        guard metadataSize <= patch.count - at, targetSize <= RomPatch.maxSize else {
            throw InjectorError("Het patchbestand is beschadigd (ongeldige grootte).")
        }
        at += metadataSize
        guard sourceSize == source.count else {
            throw InjectorError("Deze patch hoort bij een andere versie van de ROM (grootte \(sourceSize) bytes verwacht).")
        }
        var target = [UInt8](repeating: 0, count: targetSize)
        var output = 0, sourceRelative = 0, targetRelative = 0
        let end = patch.count - 12
        while at < end {
            let data = try RomPatch.number(patch, &at)
            let length = (data >> 2) + 1
            guard output + length <= targetSize else { throw InjectorError("BPS-patch schrijft buiten de ROM.") }
            switch data & 3 {
            case 0:  // source read
                guard output + length <= source.count else { throw InjectorError("BPS-patch leest buiten de ROM.") }
                target.replaceSubrange(output..<(output + length), with: source[output..<(output + length)])
            case 1:  // target read
                guard at + length <= end else { throw InjectorError("Patch is afgekapt.") }
                target.replaceSubrange(output..<(output + length), with: patch[at..<(at + length)])
                at += length
            case 2:  // source copy
                let offset = try RomPatch.number(patch, &at)
                sourceRelative += (offset & 1 == 1 ? -1 : 1) * (offset >> 1)
                guard sourceRelative >= 0, sourceRelative + length <= source.count else {
                    throw InjectorError("BPS-patch leest buiten de ROM.")
                }
                target.replaceSubrange(output..<(output + length), with: source[sourceRelative..<(sourceRelative + length)])
                sourceRelative += length
            default:  // target copy, byte by byte: the ranges may overlap
                let offset = try RomPatch.number(patch, &at)
                targetRelative += (offset & 1 == 1 ? -1 : 1) * (offset >> 1)
                guard targetRelative >= 0, targetRelative + length <= targetSize else {
                    throw InjectorError("BPS-patch is ongeldig.")
                }
                for i in 0..<length { target[output + i] = target[targetRelative + i] }
                targetRelative += length
            }
            output += length
        }
        try RomPatch.checkFooter(patch, source: source, target: target)
        return target
    }
}

enum Ups {
    static func apply(_ patch: [UInt8], to source: [UInt8]) throws -> [UInt8] {
        var at = 4
        let sizeA = try RomPatch.number(patch, &at)
        let sizeB = try RomPatch.number(patch, &at)
        // UPS works both ways; it applies to whichever size the ROM has.
        guard source.count == sizeA || source.count == sizeB else {
            throw InjectorError("Deze patch hoort bij een andere versie van de ROM (grootte klopt niet).")
        }
        let targetSize = source.count == sizeA ? sizeB : sizeA
        guard targetSize <= RomPatch.maxSize else {
            throw InjectorError("Het patchbestand is beschadigd (ongeldige grootte).")
        }
        var target = Array(source.prefix(targetSize))
        if target.count < targetSize { target += [UInt8](repeating: 0, count: targetSize - target.count) }
        var position = 0
        let end = patch.count - 12
        while at < end {
            position += try RomPatch.number(patch, &at)
            guard position <= RomPatch.maxSize else {
                throw InjectorError("Het patchbestand is beschadigd (ongeldige grootte).")
            }
            while at < end {
                let byte = patch[at]
                at += 1
                if position < targetSize {
                    target[position] = (position < source.count ? source[position] : 0) ^ byte
                }
                position += 1
                if byte == 0 { break }
            }
        }
        let forward = source.count == sizeA
        try RomPatch.checkFooter(patch, source: forward ? source : target, target: forward ? target : source)
        return target
    }
}
