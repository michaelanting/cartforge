import Foundation

/// Where the app keeps its templates and scratch folders.
public enum AppPaths {
    public static var support: URL { testSupport ?? userSupport }

    /// The user's own data folder, also in a test run (which only reads installed templates from it).
    static var userSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    /// A temporary folder in a test run (`swift test`), so tests can never change the user's
    /// projects, unique IDs or templates.
    static let testSupport: URL? = {
        guard ["swiftpm-testing-helper", "xctest"].contains(ProcessInfo.processInfo.processName) else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("cartforge-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }()

    /// "CartForge", or the folder a test build names in its Info.plist (`CartForgeSupportFolder`,
    /// set by scripts/test-update.sh), so a test app never touches the user's projects. A plain
    /// folder name only.
    static var folderName: String {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CartForgeSupportFolder") as? String,
              !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return "CartForge" }
        return name
    }

    /// Moves the data folder of the app's old name ("NSUIMac") to the new one, once.
    public static func migrateLegacyFolder() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let legacy = base.appendingPathComponent("NSUIMac", isDirectory: true)
        guard folderName == "CartForge", fm.fileExists(atPath: legacy.path), !fm.fileExists(atPath: support.path) else { return }
        try? fm.moveItem(at: legacy, to: support)
    }

    public static var gbaTemplate: URL { support.appendingPathComponent("templates/gba", isDirectory: true) }
    public static var gbTemplate: URL { support.appendingPathComponent("templates/gbc", isDirectory: true) }
    static var jobs: URL { support.appendingPathComponent("jobs", isDirectory: true) }

    /// Removes build folders left by a build that never finished (the app quit or crashed). Only
    /// folders older than a day: another CartForge window may be building right now.
    public static func removeStaleJobs() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: jobs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture
            if Date().timeIntervalSince(changed) > 24 * 3600 { try? fm.removeItem(at: folder) }
        }
    }
}

/// Writes all files of a template into a fresh folder, then swaps it in.
func replaceFolder(_ directory: URL, files: [(String, [UInt8])]) throws {
    let fm = FileManager.default
    let parent = directory.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let staging = parent.appendingPathComponent(".\(directory.lastPathComponent)-\(UUID().uuidString)")
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: staging) }  // only still there when something below failed
    for (name, data) in files { try writeFile(data, to: staging.appendingPathComponent(name)) }
    if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
    try fm.moveItem(at: staging, to: directory)
}

private func readFolder(_ directory: URL, names: [String]) -> [[UInt8]]? {
    let urls = names.map { directory.appendingPathComponent($0) }
    guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
    return try? urls.map(readFile)
}

// MARK: - GBA

/// Nintendo's signed GBA exheader, empty RomFS and boot logo, shared by every GBA VC title.
/// Port of ciaGoober's GbaTemplate.cs (MIT).
public struct GbaTemplate: Sendable {
    let exheader: [UInt8]
    let romFs: [UInt8]
    let logo: [UInt8]

    private static let fileNames = ["exheader.bin", "romfs.bin", "logo.bin"]
    /// The copy pinned by vcinject and ciaGoober: remote name and SHA-256 per file.
    private static let downloadBase =
        "https://raw.githubusercontent.com/vedoot/vcoven/9aed5e2b31d5f19eb76098153bfbfa38ca6e3dd5/template/"
    private static let downloads: [(remote: String, sha256: String)] = [
        ("exheader.bin", "44f8f254992ba7355b85d41262336ec10e1252dc0750a1628a609a2143cb32a9"),
        ("romfs.bin", "afcd2d8fd818654d196a385f7207d8011644f89b168dbf6fa9c4904515088f3d"),
        ("logo.darc.lz", "2a98c49d919e254e15dc213cab47a800ed63b248dcd43119e8fb82d9e62ae51c"),
    ]
    static var donorHint: String {
        String(localized: "Importeer een ontsleutelde GBA Virtual Console-CIA bij Instellingen → GBA-donor: een inject van NSUI of een 3DS Ambassador GBA-game, opnieuw gebouwd in GodMode9 met Build CIA (standard).")
    }

    private var problem: String? {
        if exheader.count != Ncch.exheaderFullSize { return String(localized: "exheader heeft de verkeerde grootte") }
        if !romFs.starts(withASCII: "IVFC") { return String(localized: "RomFS is geen IVFC-image") }
        if (try? RomFs.read(romFs)) == nil { return String(localized: "RomFS is onvolledig of beschadigd") }
        if logo.isEmpty { return String(localized: "bootlogo is leeg") }
        return nil
    }

    public static func isInstalled(at directory: URL = AppPaths.gbaTemplate) -> Bool {
        (try? load(from: directory)) != nil
    }

    static func load(from directory: URL) throws -> GbaTemplate {
        guard let parts = readFolder(directory, names: fileNames) else {
            throw InjectorError("De GBA-template is niet geïnstalleerd. \(donorHint)")
        }
        let template = GbaTemplate(exheader: parts[0], romFs: parts[1], logo: parts[2])
        if let problem = template.problem {
            throw InjectorError("De GBA-template is beschadigd (\(problem)). \(donorHint)")
        }
        return template
    }

    /// Loads the installed template, else downloads the pinned copy (SHA-256 checked).
    static func ensure(at directory: URL, log: (String) -> Void) async throws -> GbaTemplate {
        if let template = try? load(from: directory) { return template }
        log(String(localized: "GBA Virtual Console-template downloaden…"))
        try await download(to: directory)
        return try load(from: directory)
    }

    public static func download(to directory: URL = AppPaths.gbaTemplate) async throws {
        var parts: [[UInt8]] = []
        for (remote, sha256) in downloads {
            guard let url = URL(string: downloadBase + remote) else { continue }
            let data: Data, response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(from: url)
            } catch {
                throw InjectorError("Download van de GBA-template mislukt (\(error.localizedDescription)). \(donorHint)")
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200, Array(data).sha256.hex == sha256 else {
                throw InjectorError("Download van \(remote) heeft de verkeerde checksum. \(donorHint)")
            }
            parts.append(Array(data))
        }
        try save(GbaTemplate(exheader: parts[0], romFs: parts[1], logo: parts[2]), to: directory)
    }

    /// Extracts the template from a decrypted GBA VC .cia, .cxi or .app.
    public static func importDonor(_ donor: URL, to directory: URL = AppPaths.gbaTemplate) throws {
        let parts = try Ncch.parseTitle(donor)
        let code = parts.exefsFiles[".code"] ?? []
        guard code.count >= 0x10, code.matches(ascii: ".CAA", at: code.count - 0x10) else {
            throw InjectorError("Dit is geen GBA Virtual Console-titel (geen AGB_FIRM-footer).")
        }
        let logo = parts.exefsFiles["logo"].flatMap { $0.isEmpty ? nil : $0 } ?? parts.logoRegion
        try save(GbaTemplate(exheader: parts.exheader, romFs: parts.romFs, logo: logo), to: directory)
    }

    public static func remove(at directory: URL = AppPaths.gbaTemplate) throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private static func save(_ template: GbaTemplate, to directory: URL) throws {
        if let problem = template.problem { throw InjectorError("Template afgewezen: \(problem).") }
        try replaceFolder(directory, files: zip(fileNames, [template.exheader, template.romFs, template.logo])
            .map { ($0, $1) })
    }
}

// MARK: - GB/GBC

/// Nintendo's GBC Virtual Console emulator from a title the user owns: the signed exheader, the
/// emulator (.code), the boot logo and the RomFS without the game. The emulator loads the one
/// file in /rom/ and runs both GB and GBC games. Port of ciaGoober's VcTemplate.cs (MIT).
/// Nothing of it is bundled or downloaded.
public struct GbVcTemplate: Sendable {
    let exheader: [UInt8]
    let code: [UInt8]
    let logo: [UInt8]
    let files: [String: [UInt8]]
    let romName: String

    private static let fileNames = ["exheader.bin", "code.bin", "logo.bin", "romfs.bin", "romName.txt"]
    static var donorHint: String {
        String(localized: "Importeer een ontsleutelde Game Boy Color Virtual Console-titel bij Instellingen → GB/GBC-donor (GodMode9: Title manager → de game → Build CIA (standard)).")
    }

    private var problem: String? {
        if exheader.count != Ncch.exheaderFullSize { return String(localized: "exheader heeft de verkeerde grootte") }
        if code.isEmpty { return String(localized: "emulatorcode is leeg") }
        if logo.isEmpty { return String(localized: "bootlogo is leeg") }
        if files["/config.ini"] == nil { return String(localized: "RomFS heeft geen config.ini") }
        if !romName.hasPrefix("/rom/") || romName.count == 5 { return String(localized: "ROM-pad ligt niet in /rom/") }
        return nil
    }

    public static func isInstalled(at directory: URL = AppPaths.gbTemplate) -> Bool {
        (try? load(from: directory)) != nil
    }

    /// The donor's SELECT/START border (`face_cgb.ttp`), if the template has a readable one.
    public static func donorFace(at directory: URL = AppPaths.gbTemplate) -> [UInt8]? {
        guard let face = (try? load(from: directory))?.files[Border.facePath], (try? Ttpf(face)) != nil else { return nil }
        return face
    }

    static func load(from directory: URL) throws -> GbVcTemplate {
        guard let parts = readFolder(directory, names: fileNames) else {
            throw InjectorError("De GB/GBC-template is niet geïnstalleerd. \(donorHint)")
        }
        let template: GbVcTemplate
        do {
            template = GbVcTemplate(exheader: parts[0], code: parts[1], logo: parts[2],
                                    files: try RomFs.read(parts[3]),
                                    romName: String(decoding: parts[4], as: UTF8.self))
        } catch {
            throw InjectorError("De GB/GBC-template is beschadigd (\(error.localizedDescription)). \(donorHint)")
        }
        if let problem = template.problem {
            throw InjectorError("De GB/GBC-template is beschadigd (\(problem)). \(donorHint)")
        }
        return template
    }

    /// Extracts the template from a decrypted GBC VC .cia, .cxi or .app.
    public static func importDonor(_ donor: URL, to directory: URL = AppPaths.gbTemplate) throws {
        let parts = try Ncch.parseTitle(donor)
        guard let code = parts.exefsFiles[".code"] else {
            throw InjectorError("Dit is geen Game Boy Virtual Console-titel (geen emulatorcode).")
        }
        let files = parts.romFs.isEmpty ? [:] : try RomFs.read(parts.romFs)
        let games = files.keys.filter { $0.hasPrefix("/rom/") }
        guard files["/config.ini"] != nil, games.count == 1, let romName = games.first,
              let game = files[romName] else {
            throw InjectorError("Dit is geen Game Boy Virtual Console-titel (geen /rom/ en config.ini in de RomFS).")
        }
        guard game.count >= GbRom.minRomSize, GbRom.headerValid(game) else {
            throw InjectorError("De game in de donor is geen Game Boy-ROM.")
        }
        guard GbRom.isColor(game) else {
            throw InjectorError("Dit is een Game Boy-titel. Gebruik een Game Boy Color-titel: die emulator speelt ook Game Boy-games.")
        }
        let kept = files.filter { !$0.key.hasPrefix("/rom/") && !$0.key.lowercased().hasSuffix(".patch") }
        let logo = parts.exefsFiles["logo"].flatMap { $0.isEmpty ? nil : $0 } ?? parts.logoRegion
        let template = GbVcTemplate(exheader: parts.exheader, code: code, logo: logo, files: kept, romName: romName)
        if let problem = template.problem { throw InjectorError("Template afgewezen: \(problem).") }
        try replaceFolder(directory, files: [
            ("exheader.bin", template.exheader), ("code.bin", code), ("logo.bin", logo),
            ("romfs.bin", try RomFs.build(kept)), ("romName.txt", Array(romName.utf8)),
        ])
    }

    public static func remove(at directory: URL = AppPaths.gbTemplate) throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}
