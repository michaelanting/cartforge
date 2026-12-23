import Foundation
import Testing
@testable import InjectorCore

/// A 3DS that answers with errors: which files it has, which error reading them gives, and what was
/// written to it.
private final class FakeServer: SdAccess, @unchecked Sendable {
    let label = "fake"
    var files: [String: [UInt8]]
    var getError: Error?
    var listError: Error?
    private(set) var written: [String] = []

    init(_ files: [String: [UInt8]] = [:]) { self.files = files }

    func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void,
             progress: (@Sendable (Double) -> Void)?) async throws {
        written.append(sdPath)
        files[sdPath] = try readFile(local)
    }

    func list(_ folder: String) async throws -> [String] {
        if let listError { throw listError }
        let names = files.keys.filter { ($0 as NSString).deletingLastPathComponent == folder }
        guard !names.isEmpty else { throw SdFileMissing("missing") }
        return names.map { ($0 as NSString).lastPathComponent }
    }

    func get(_ sdPath: String) async throws -> [UInt8] {
        if let getError { throw getError }
        guard let data = files[sdPath] else { throw SdFileMissing("missing") }
        return data
    }
}

struct SaveSafetyTests {
    private let path = "/roms/nds/saves/Game.sav"
    private let timeout = InjectorError(verbatim: "timeout")

    private func plan(_ save: [UInt8] = [1, 2, 3]) throws -> SaveTransfer.Plan {
        try SaveTransfer.nds(save: save, romSdPath: "sd:/roms/nds/Game.nds")
    }

    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cartforge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// What the backup folder holds, for a save with recognisable contents.
    private func isBackedUp(_ data: [UInt8]) -> Bool {
        let files = FileManager.default.enumerator(at: SaveTransfer.overwrittenSavesFolder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        return files.contains { (try? Data(contentsOf: $0)).map(Array.init) == data }
    }

    // MARK: Overwriting

    @Test func unreadableSaveIsNotOverwritten() async throws {
        let server = FakeServer([path: [9, 9, 9]])
        server.getError = timeout
        await #expect(throws: InjectorError.self) { try await SaveTransfer.put(plan(), to: server) { _ in } }
        // Also when the folder cannot be read either.
        server.listError = timeout
        await #expect(throws: InjectorError.self) { try await SaveTransfer.put(plan(), to: server) { _ in } }
        #expect(server.written.isEmpty)
        #expect(server.files[path] == [9, 9, 9])
    }

    @Test func missingSaveIsWritten() async throws {
        let server = FakeServer()
        try await SaveTransfer.put(plan(), to: server) { _ in }
        #expect(server.files[path] == [1, 2, 3])
        // A server that answers a missing file with another error: its folder shows it is not there.
        let odd = FakeServer(["/roms/nds/saves/Other.sav": [5]])
        odd.getError = timeout
        try await SaveTransfer.put(plan(), to: odd) { _ in }
        #expect(odd.files[path] == [1, 2, 3])
    }

    @Test func exportToACardKeepsTheOldSave() async throws {
        let card = try scratch()
        defer { try? FileManager.default.removeItem(at: card) }
        let old = Array("old \(UUID().uuidString)".utf8)
        let file = card.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(old).write(to: file)
        let placed = try await SaveTransfer.put(plan(), to: SdCardAccess(root: card)) { _ in }
        #expect(try Data(contentsOf: file) == Data([1, 2, 3]))
        #expect(isBackedUp(old))
        #expect(placed.notes.count == (try plan().notes.count) + 1)
    }

    @Test(arguments: ["sd:/../../x/game.nds", "", "sd:/roms/nds/"])
    func savePathOutsideTheCardIsRefused(_ romPath: String) {
        #expect(throws: InjectorError.self) { try SaveTransfer.nds(save: [1], romSdPath: romPath) }
    }

    @Test func cardThatWasPulledOutIsAnError() async throws {
        let card = SdCardAccess(root: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        await #expect(throws: InjectorError.self) { try await card.getIfPresent("/a.sav") }
        await #expect(throws: InjectorError.self) { try await card.listIfPresent("/") }
        await #expect(throws: InjectorError.self) { try await card.put([1], at: "/a.sav") { _ in } }
    }

    // MARK: DS settings

    @Test func defaultSettingsReplaceOnlyOwnFile() async throws {
        let rom = "sd:/roms/nds/Game.nds", ini = DsGameSettings.sdPath(forRom: "sd:/roms/nds/Game.nds")
        var forced = DsGameSettings()
        forced.widescreen = 2
        let server = FakeServer()
        try await DsGameSettings().put(forRom: rom, to: server) { _ in }
        #expect(server.written.isEmpty)
        try await forced.put(forRom: rom, to: server) { _ in }
        #expect(server.files[ini] == Array(forced.iniText.utf8))
        try await DsGameSettings().put(forRom: rom, to: server) { _ in }
        #expect(server.files[ini] == Array(DsGameSettings().iniText.utf8))
        // Changed on the 3DS: the user's own file stays.
        let own = Array("[GAMESETTINGS]\nDSI_MODE = 1\nLANGUAGE = 3\n".utf8)
        server.files[ini] = own
        try await DsGameSettings().put(forRom: rom, to: server) { _ in }
        #expect(server.files[ini] == own)
    }

    // MARK: Back up all saves

    @Test func savesWithTheSameNameGetTheirOwn() {
        var taken: Set<String> = []
        #expect(SaveBackup.uniqueName("Frogger (USA).sav", uniqueId: 0xC0001, taken: &taken) == "Frogger (USA).sav")
        #expect(SaveBackup.uniqueName("frogger (usa).sav", uniqueId: 0xC0002, taken: &taken) == "frogger (usa) [C0002].sav")
        #expect(SaveBackup.uniqueName("Frogger (USA).sav", uniqueId: 0xC0002, taken: &taken) == "Frogger (USA) [C0002] 2.sav")
        #expect(taken.count == 3)
    }

    @Test func zipHoldsEverySave() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saves = folder.appendingPathComponent("saves"), out = folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        for name in ["a.sav", "b.sav"] { try Data(name.utf8).write(to: saves.appendingPathComponent(name)) }
        let zip = folder.appendingPathComponent("saves.zip")
        try await SaveBackup.zip(saves, to: zip)
        let unzip = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, out.path])
        #expect(unzip.status == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["a.sav", "b.sav"])
    }

    @Test func gbaTypeIsDetectedWhenUnknown() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Game.gba")
        try Data([UInt8](repeating: 0, count: 0x200) + Array("EEPROM_V122".utf8) + [UInt8](repeating: 0, count: 0x200)).write(to: url)
        let rom = RomInfo(url: url, system: .gba, gameCode: "TEST", titleLines: ["", "", ""], internalTitle: "")
        let type = GbaSaveType.detect(try readFile(url))
        let save = (0..<type.saveBytes).map { UInt8(truncatingIfNeeded: $0) }
        let server = FakeServer()
        let backup = "/3ds/Checkpoint/saves/0xC1234 Game"
        // The fake lists files only, so give the folders entries of their own.
        server.files = ["/3ds/Checkpoint/saves/0xC1234 Game": [], backup + "/20260101": [], backup + "/20260101/00000001.sav":
            try SaveTransfer.gba(save: save, saveType: type, uniqueId: 0xC1234, shortTitle: "Game").files[0].data]
        let pulled = try await SaveTransfer.pull(rom: rom, uniqueId: 0xC1234, ndsSdPath: "", gbaSaveType: nil, from: server)
        #expect(pulled.data == save)
    }

    // MARK: Tools

    /// curl reads "[!]" as a pattern unless told not to; it then stops before connecting.
    @Test(arguments: ["Game [!].nds", "Game [C1234].cia", "Game {1,2}.nds"])
    func uploadAcceptsBracketsInTheName(_ name: String) async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(name)
        try Data([1]).write(to: file)
        let error = await #expect(throws: InjectorError.self) {
            try await FtpUpload.upload(file, to: "/cias/\(name)", target: .init(host: "127.0.0.1", port: 9)) { _ in }
        }
        #expect(error?.message.contains("curl 7") == true, "\(error?.message ?? "")")
    }

    @Test func processOutputIsComplete() async throws {
        for _ in 0..<60 {
            let result = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/head"), ["-c", "300001", "/dev/zero"])
            #expect(result.output.count == 300_001)
        }
        await #expect(throws: (any Error).self) { try await ProcessRunner.run(URL(fileURLWithPath: "/nonexistent"), []) }
    }
}
