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

    @Test func httpRanges() {
        #expect(HttpRange.parse("bytes=0-499", size: 1000) == 0...499)
        #expect(HttpRange.parse(" bytes=500-", size: 1000) == 500...999)
        #expect(HttpRange.parse("bytes=-100", size: 1000) == 900...999)
        #expect(HttpRange.parse("bytes=-5000", size: 1000) == 0...999)
        #expect(HttpRange.parse("bytes=900-5000", size: 1000) == 900...999)
        #expect(HttpRange.parse("bytes=500-100", size: 1000) == nil)
        #expect(HttpRange.parse("bytes=1000-", size: 1000) == nil)
        #expect(HttpRange.parse("bytes=abc", size: 1000) == nil)
        #expect(HttpRange.parse("items=0-1", size: 1000) == nil)
    }

    @Test func versionOrder() {
        #expect(Version.isNewer("1.10", than: "1.9"))
        #expect(Version.isNewer("0.6.0", than: "0.5.1"))
        #expect(!Version.isNewer("1.0", than: "1.0.0"))
        #expect(!Version.isNewer("0.5.1", than: "0.5.1"))
        #expect(!Version.isNewer("0.4.9", than: "0.5"))
    }

    @Test func updateCheckOnlyOpensOwnReleasePages() {
        let own = "https://github.com/michaelanting/cartforge/releases/tag/v0.6.0"
        #expect(ReleasePage.url(from: own).absoluteString == own)
        #expect(ReleasePage.url(from: "https://evil.example/cartforge/releases/tag/v9") == ReleasePage.latest)
        #expect(ReleasePage.url(from: "http://github.com/michaelanting/cartforge/releases/tag/v9") == ReleasePage.latest)
        #expect(ReleasePage.url(from: "https://github.com/someone/else/releases/tag/v9") == ReleasePage.latest)
        #expect(ReleasePage.url(from: nil) == ReleasePage.latest)
    }
}

/// libretro-thumbnails serves git symlinks as text: follow them, but only inside the repository.
@Suite struct ArtSymlinkTests {
    @Test func recognizesImagesAndSymlinkText() {
        #expect(ArtDatabase.imageKind(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])) == "png")
        #expect(ArtDatabase.imageKind(Data([0xFF, 0xD8, 0xFF, 0xE0])) == "jpeg")
        #expect(ArtDatabase.imageKind(Data("Pokemon - Platinum Version (USA).png".utf8)) == nil)
        #expect(ArtDatabase.imageKind(Data()) == nil)
        #expect(ArtDatabase.symlinkTarget(Data("Pokemon - Platinum Version (USA).png".utf8)) == "Pokemon - Platinum Version (USA).png")
        #expect(ArtDatabase.symlinkTarget(Data("<html>\nnot found</html>".utf8)) == nil)
        #expect(ArtDatabase.symlinkTarget(Data(repeating: 0x41, count: 600)) == nil)
    }

    @Test func resolvesInsideTheRepositoryOnly() {
        let from = "Named_Titles/Pokemon - Platinum Version (Europe).png"
        #expect(ArtDatabase.resolve("Pokemon - Platinum Version (USA).png", from: from) == "Named_Titles/Pokemon - Platinum Version (USA).png")
        #expect(ArtDatabase.resolve("../Named_Boxarts/A.png", from: from) == "Named_Boxarts/A.png")
        #expect(ArtDatabase.resolve("../../other-repo/A.png", from: from) == nil)
        #expect(ArtDatabase.resolve("/etc/A.png", from: from) == nil)
    }
}

/// The release notes the workflow puts in the appcast and the GitHub release.
@Suite struct ChangelogTests {
    private let text = """
    # Changelog

    ## [Unreleased]
    ### Added
    - Next thing.

    ## [0.8.0] - 2026-12-22
    ### Added
    - CartForge updates itself.

    ### Fixed
    - A bug.

    ## [0.7.1] - 2026-12-22
    ### Fixed
    - Art.
    ## [0.7.0] - 2026-12-21
    ### Changed
    """

    @Test func sectionOfOneVersion() {
        #expect(Changelog.section(version: "0.8.0", in: text)
                == "### Added\n- CartForge updates itself.\n\n### Fixed\n- A bug.")
        #expect(Changelog.section(version: "0.7.1", in: text) == "### Fixed\n- Art.")
        #expect(Changelog.section(version: "Unreleased", in: text) == "### Added\n- Next thing.")
    }

    @Test func missingOrEmptySectionIsNil() {
        #expect(Changelog.section(version: "0.9.0", in: text) == nil)
        #expect(Changelog.section(version: "0.7.0", in: text) == nil)  // last block, headings only
        #expect(Changelog.section(version: "0.8", in: text) == nil)    // no prefix match
        #expect(Changelog.section(version: "0.8.0", in: "") == nil)
    }

    @Test func windowsLineEndings() {
        #expect(Changelog.section(version: "1.0.0", in: "## [1.0.0]\r\n- One.\r\n") == "- One.")
    }

    @Test func brokenBorderFilesAreRefused() {
        // Too short, wrong magic, and a header that is not 512x256.
        #expect(throws: InjectorError.self) { try Ttpf(Array("TTPF".utf8) + [3, 0, 0, 0]) }
        var bytes = [UInt8](repeating: 0, count: 0x20 + 512 * 256 * 4 + 16)
        #expect(throws: InjectorError.self) { try Ttpf(bytes) }
        bytes.replaceSubrange(0..<4, with: Array("TTPF".utf8))
        bytes[0x15] = 0x01; bytes[0x17] = 0x01
        #expect(throws: InjectorError.self) { try Ttpf(bytes) }
        // A face from a donor that cannot be read is an error at build time, not a crash.
        #expect(throws: InjectorError.self) { try Border.face(.drawn(ColorRGB(r: 1, g: 2, b: 3)), donor: [1, 2, 3]) }
    }

    @Test func borderThatIsNoImageIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("border-\(UUID().uuidString).png")
        try Data("not a picture".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { try Border.custom(url) }
    }
}
