import Foundation
import Testing
@testable import InjectorCore

/// Builds real CIAs with the bundled makerom and bannertool and the templates installed on this
/// Mac, then reads them back. Skipped when the tools (scripts/fetch-tools.sh) or a template are
/// missing, e.g. on CI.
@Suite(.serialized)
struct EndToEndTests {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let toolsFolder = packageRoot.appendingPathComponent("Vendor/tools", isDirectory: true)

    static var toolsPresent: Bool {
        let fm = FileManager.default
        return ["makerom", "bannertool"].allSatisfy {
            fm.isExecutableFile(atPath: toolsFolder.appendingPathComponent($0).path)
        }
    }

    /// The user's templates; a test run only copies them (see `AppPaths.testSupport`).
    static var installed: URL { AppPaths.userSupport.appendingPathComponent("templates", isDirectory: true) }
    static var gbReady: Bool { toolsPresent && GbVcTemplate.isInstalled(at: installed.appendingPathComponent("gbc")) }
    static var gbaReady: Bool { toolsPresent && GbaTemplate.isInstalled(at: installed.appendingPathComponent("gba")) }

    @Test("GBC ROM to CIA and back", .enabled(if: gbReady, "needs Vendor/tools and the GB/GBC template"))
    func gbcRoundTrip() async throws {
        try await withScratch(template: "gbc") { folder in
            let romURL = folder.appendingPathComponent("Test GBC (Homebrew).gbc")
            let rom = Self.gbcRom()
            try Data(rom).write(to: romURL)

            let cia = try await Self.build(romURL, into: folder)
            let report = try CiaVerifier.verify(cia)
            #expect(CiaVerifier.uniqueId(of: cia) == BuildJob(rom: try RomInfo.read(romURL), output: cia).uniqueId)
            #expect(report.ok, "\(report.lines.joined(separator: "\n"))")

            let parts = try Ncch.parse(Ncch.firstCiaContent(Array(try Data(contentsOf: cia))))
            let files = try RomFs.read(parts.romFs)
            #expect(files["/config.ini"] != nil)
            let games = files.filter { $0.key.hasPrefix("/rom/") }
            #expect(games.count == 1)
            #expect(games.first?.value == rom)
        }
    }

    @Test("GBA ROM to CIA and back", .enabled(if: gbaReady, "needs Vendor/tools and the GBA template"))
    func gbaRoundTrip() async throws {
        try await withScratch(template: "gba") { folder in
            let romURL = folder.appendingPathComponent("Test GBA (Homebrew).gba")
            let rom = Self.gbaRom()
            try Data(rom).write(to: romURL)

            let cia = try await Self.build(romURL, into: folder)
            let report = try CiaVerifier.verify(cia)
            #expect(CiaVerifier.uniqueId(of: cia) == BuildJob(rom: try RomInfo.read(romURL), output: cia).uniqueId)
            #expect(report.ok, "\(report.lines.joined(separator: "\n"))")

            let parts = try Ncch.parse(Ncch.firstCiaContent(Array(try Data(contentsOf: cia))))
            let code = try #require(parts.exefsFiles[".code"])
            #expect(code.count > rom.count + 0x10)
            #expect(Array(code.prefix(rom.count)) == rom)
            #expect(Array(code[(code.count - 0x10)..<(code.count - 0x0C)]) == Array(".CAA".utf8))
        }
    }

    // MARK: - Helpers

    private static func build(_ romURL: URL, into folder: URL) async throws -> URL {
        let job = BuildJob(rom: try RomInfo.read(romURL), output: folder.appendingPathComponent("x.cia"))
        return try await Builder.build(job) { _ in }
    }

    /// Runs `body` with the bundled tools, a temp folder and a copy of the installed template.
    private func withScratch(template: String, _ body: (URL) async throws -> Void) async throws {
        let fm = FileManager.default
        try #require(AppPaths.support != AppPaths.userSupport)
        let copy = AppPaths.support.appendingPathComponent("templates/\(template)")
        try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: copy)
        try fm.copyItem(at: Self.installed.appendingPathComponent(template), to: copy)
        let folder = fm.temporaryDirectory.appendingPathComponent("cartforge-e2e-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: folder)
            try? fm.removeItem(at: copy)
        }
        try await Tools.$testDirectory.withValue(Self.toolsFolder) { try await body(folder) }
    }

    /// Same layout as scripts/make-test-roms.py: CGB flag, MBC5 + RAM + battery, 32 KiB RAM.
    static func gbcRom() -> [UInt8] {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x134..<0x13B, with: Array("TESTGBC".utf8))
        rom[0x143] = 0x80
        rom[0x147] = 0x1B
        rom[0x148] = 0x00
        rom[0x149] = 0x03
        var checksum: UInt8 = 0
        for value in rom[0x134..<0x14D] { checksum = checksum &- value &- 1 }
        rom[0x14D] = checksum
        return rom
    }

    /// Same layout as scripts/make-test-roms.py: header with checksum, Flash 1M + RTC signatures.
    static func gbaRom() -> [UInt8] {
        var rom = [UInt8](repeating: 0, count: 0x40000)
        rom.replaceSubrange(0xA0..<0xA7, with: Array("TESTGBA".utf8))
        rom.replaceSubrange(0xAC..<0xB0, with: Array("ATSE".utf8))
        rom.replaceSubrange(0xB0..<0xB2, with: Array("01".utf8))
        rom[0xB2] = 0x96
        let sum = rom[0xA0..<0xBD].reduce(0) { $0 + Int($1) }
        rom[0xBD] = UInt8(truncatingIfNeeded: -sum - 0x19)
        rom.replaceSubrange(0x1000..<0x100C, with: Array("FLASH1M_V103".utf8))
        rom.replaceSubrange(0x2000..<0x200B, with: Array("SIIRTC_V001".utf8))
        return rom
    }
}
