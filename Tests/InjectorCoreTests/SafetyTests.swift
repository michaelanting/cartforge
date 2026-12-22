import Foundation
import Testing
@testable import InjectorCore

/// Corrupt input and unsafe paths: these must give an error, never a crash or lost data.
struct SafetyTests {
    /// A BPS/UPS number, as in the format.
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

    @Test func overlongNumberInPatchIsRefused() {
        // Thirty bytes without the end bit: would overflow an Int.
        let patch = Array("BPS1".utf8) + [UInt8](repeating: 0x7F, count: 30) + [UInt8](repeating: 0, count: 12)
        #expect(throws: InjectorError.self) { try RomPatch.apply(patch, to: [1, 2, 3]) }
    }

    @Test func hugeTargetSizeIsRefused() {
        let source: [UInt8] = [1, 2, 3, 4]
        let patch = Array("BPS1".utf8) + number(source.count) + number(1 << 40) + number(0)
            + [UInt8](repeating: 0, count: 12)
        #expect(throws: InjectorError.self) { try RomPatch.apply(patch, to: source) }
        let ups = Array("UPS1".utf8) + number(source.count) + number(1 << 40) + [UInt8](repeating: 0, count: 12)
        #expect(throws: InjectorError.self) { try RomPatch.apply(ups, to: source) }
    }

    @Test func bpsTargetCopyOutsideTheRomIsRefused() {
        let source: [UInt8] = [1, 2, 3, 4]
        // TargetCopy of 4 bytes starting at offset 100 of a 4-byte target.
        let patch = Array("BPS1".utf8) + number(4) + number(4) + number(0)
            + number(((4 - 1) << 2) | 3) + number(100 << 1) + [UInt8](repeating: 0, count: 12)
        #expect(throws: InjectorError.self) { try RomPatch.apply(patch, to: source) }
    }

    @Test(arguments: ["sd:/roms/nds/game.nds", "sd:/game.dsi", "  sd:/roms/Pokémon.nds  "])
    func validDsPaths(_ path: String) {
        #expect(BuildJob.ndsSdPathProblem(path) == nil)
    }

    @Test(arguments: ["sd:/roms/nds/", "sd:/", "/roms/game.nds", "sd:/roms/../game.nds", "sd:/.nds", "sd:/game.gba"])
    func invalidDsPaths(_ path: String) {
        #expect(BuildJob.ndsSdPathProblem(path) != nil)
    }

    @Test func sdCopyNeverReplacesAFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("roms/nds")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keep = folder.appendingPathComponent("other.nds")
        try Data([1, 2, 3]).write(to: keep)
        let local = root.appendingPathComponent("game.nds")
        try Data([4, 5, 6]).write(to: local)
        let sd = SdCardAccess(root: root)

        await #expect(throws: InjectorError.self) { try await sd.put(local, at: "/roms/nds", log: { _ in }) }
        await #expect(throws: InjectorError.self) { try await sd.put(local, at: "/roms/nds/", log: { _ in }) }
        await #expect(throws: InjectorError.self) { try await sd.put(local, at: "/../escape.nds", log: { _ in }) }
        #expect(FileManager.default.fileExists(atPath: keep.path))

        // A normal copy replaces the file and leaves no partial file behind.
        try Data([9]).write(to: folder.appendingPathComponent("game.nds"))
        try await sd.put(local, at: "/roms/nds/game.nds", log: { _ in })
        #expect(try Data(contentsOf: folder.appendingPathComponent("game.nds")) == Data([4, 5, 6]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["game.nds", "other.nds"])
    }

    @Test func outputNameGetsTheIdOnlyWhenNeeded() {
        #expect(Builder.outputName(for: "Pokémon Crystal", uniqueId: 0xC1234, sharedWithOthers: false) == "Pokemon Crystal.cia")
        #expect(Builder.outputName(for: "Pokémon Crystal", uniqueId: 0xC1234, sharedWithOthers: true)
                == "Pokemon Crystal [C1234].cia")
        #expect(Builder.outputName(for: "ポケモン", uniqueId: 0xFF400, sharedWithOthers: false) == "game [FF400].cia")
        #expect(Builder.outputName(for: "a/b:c", uniqueId: nil, sharedWithOthers: true) == "abc.cia")
    }

    @Test func suggestedIdAvoidsIdsInTheList() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Fresh.gba")
        try Data((0..<4096).map { UInt8(($0 * 7) & 0xFF) }).write(to: url)
        let rom = RomInfo(url: url, system: .gba, gameCode: "ZZZE", titleLines: ["", "", ""], internalTitle: "")
        let first = IdRegistry.suggestedId(for: rom)
        let second = IdRegistry.suggestedId(for: rom, avoiding: [first])
        #expect(second != first)
        #expect(BuildJob.validUniqueIdRange(for: .gba).contains(second))
    }
}
