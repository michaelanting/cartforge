import Foundation

/// Converts emulator saves for the injected titles and says where each file goes on the SD card.
///
/// - NDS forwarders: nds-bootstrap reads `<rom folder>/saves/<rom name>.sav` (NTR_Forwarder's
///   default SAVE_LOCATION). Nothing to do on the console.
/// - GBA VC and GB/GBC VC: the save lives in the title's own save data, so the file goes into a
///   Checkpoint backup folder that the user restores on the console. GBA also gets a copy in
///   sd:/gm9/in/ for GodMode9's "Inject GBA VC save".
public enum SaveTransfer {
    public struct File: Sendable {
        /// Path on the SD card, starting with "/".
        public let sdPath: String
        public let data: [UInt8]
    }

    /// One thing to do on the 3DS: a short title and, optionally, details.
    public struct Step: Sendable, Hashable {
        public let title: String
        public let detail: String?
        public init(_ title: String.LocalizationValue, _ detail: String.LocalizationValue? = nil) {
            self.title = String(localized: title)
            self.detail = detail.map { String(localized: $0) }
        }
    }

    public struct Plan: Sendable {
        public var files: [File] = []
        /// What the conversion did, for the log.
        public var notes: [String] = []
        /// What the user still does on the 3DS.
        public var steps: [Step] = []
        /// Another way when the steps do not work (GodMode9 for GBA).
        public var fallback: [Step] = []
        /// The Checkpoint folder of the title, when the save goes through Checkpoint.
        public var checkpointFolder: String?
    }

    // MARK: NDS

    /// DeSmuME .dsv files end with a 122-byte footer that ends in this marker.
    private static let desmumeMarker = Array("|-DESMUME SAVE-|".utf8)

    public static func nds(save: [UInt8], romSdPath: String) throws -> Plan {
        var plan = Plan()
        var data = save
        if data.count > 122, Array(data.suffix(desmumeMarker.count)) == desmumeMarker {
            data.removeLast(122)
            plan.notes.append(String(localized: "DeSmuME-footer verwijderd (122 bytes)."))
        }
        guard !data.isEmpty else { throw InjectorError("De save is leeg.") }
        if let problem = BuildJob.ndsSdPathProblem(romSdPath) { throw InjectorError(verbatim: problem) }
        let romPath = FtpUpload.remotePath(forSdPath: romSdPath)
        let folder = (romPath as NSString).deletingLastPathComponent
        let base = ((romPath as NSString).lastPathComponent as NSString).deletingPathExtension
        plan.files.append(File(sdPath: "\(folder == "/" ? "" : folder)/saves/\(base).sav", data: data))
        plan.notes.append(String(localized: "Save: \(data.count) bytes."))
        plan.steps = [Step("Start de game", "De forwarder gebruikt de save meteen. Start de game niet terwijl hij gekopieerd wordt.")]
        return plan
    }

    // MARK: GBA

    /// Raw save of the chip size: mGBA's 16-byte RTC trailer dropped, then padded with 0xFF or cut.
    static func gbaRaw(_ save: [UInt8], saveType: GbaSaveType, notes: inout [String]) throws -> [UInt8] {
        let size = saveType.saveBytes
        guard size > 0 else { throw InjectorError("Deze game heeft geen save (save-type: geen).") }
        let valid: Set<Int> = [512, 8192, 32768, 65536, 131072]
        var data = save
        if !valid.contains(data.count), valid.contains(data.count - 16) {
            data.removeLast(16)
            notes.append(String(localized: "RTC-gegevens van de emulator verwijderd (16 bytes); de 3DS houdt de klok zelf bij."))
        }
        if data.count < size {
            notes.append(String(localized: "Aangevuld van \(data.count) naar \(size) bytes."))
            data += [UInt8](repeating: 0xFF, count: size - data.count)
        } else if data.count > size {
            notes.append(String(localized: "Ingekort van \(data.count) naar \(size) bytes (\(saveType.label))."))
            data.removeLast(data.count - size)
        }
        return data
    }

    public static func gba(save: [UInt8], saveType: GbaSaveType, uniqueId: UInt32, shortTitle: String,
                           date: Date = Date()) throws -> Plan {
        var plan = Plan()
        let raw = try gbaRaw(save, saveType: saveType, notes: &plan.notes)
        // Checkpoint copies AGB_FIRM's EEPROM data as is, and that keeps each 8-byte block in the
        // other byte order than emulators do (GodMode9 swaps them when it injects).
        var checkpoint = raw
        if saveType.rawValue <= GbaSaveType.eeprom64KLargeRom.rawValue {
            for block in stride(from: 0, to: checkpoint.count, by: 8) {
                checkpoint[block..<(block + 8)].reverse()
            }
            plan.notes.append(String(localized: "EEPROM-save: bytevolgorde per 8 bytes omgedraaid voor Checkpoint."))
        }
        let backup = checkpointFolder(uniqueId: uniqueId, shortTitle: shortTitle, date: date)
        plan.files.append(File(sdPath: backup + "/00000001.sav", data: checkpoint))
        // GodMode9 shows only ASCII, so this file name is plain ASCII.
        let gm9Name = asciiName(shortTitle).isEmpty ? "gba" : asciiName(shortTitle)
        plan.files.append(File(sdPath: "/gm9/in/\(gm9Name).sav", data: raw))
        plan.checkpointFolder = (backup as NSString).deletingLastPathComponent
        let backupName = (backup as NSString).lastPathComponent
        plan.steps = [
            Step("Start de game één keer", "Sla op in de game en sluit hem af. Zo bestaat de save op de 3DS."),
            Step("Open Checkpoint (versie 5 of nieuwer)", "Kies de game in de lijst."),
            Step("Zet de backup terug", "Kies \"\(backupName)\" en druk op Restore (Y)."),
            Step("Start de game", "Je save staat erin."),
        ]
        plan.fallback = [
            Step("Start de game en sluit hem af", "Speel daarna geen andere GBA-game."),
            Step("Herstart in GodMode9", "Zet de 3DS uit, houd START ingedrukt en druk op POWER."),
            Step("Kopieer de save", "[0:] SDCARD → gm9 → in → \(gm9Name).sav, druk op Y."),
            Step("Injecteer", "[S:] SYSNAND VIRTUAL → agbsave.bin → AGBSAVE options… → Inject GBA VC save."),
            Step("Herstart", "Druk op START en start de game."),
        ]
        return plan
    }

    // MARK: GB/GBC

    /// MBC3 + TIMER carts (Pokémon Gold/Silver/Crystal) keep a clock after the save RAM.
    private static func hasRtc(_ rom: [UInt8]) -> Bool { rom.count > 0x147 && (rom[0x147] == 0x0F || rom[0x147] == 0x10) }

    /// The VC's sav.dat: the cartridge RAM, and for clock carts 16 more bytes of clock data.
    static func gbSavDat(_ save: [UInt8], rom: [UInt8], notes: inout [String]) throws -> [UInt8] {
        let ramSize = GbRom.ramSize(rom)
        guard ramSize > 0 else { throw InjectorError("Deze game heeft geen batterij-save.") }
        var data = Array(save.prefix(ramSize))
        if data.count < ramSize {
            notes.append(String(localized: "Aangevuld van \(data.count) naar \(ramSize) bytes."))
            data += [UInt8](repeating: 0, count: ramSize - data.count)
        }
        if hasRtc(rom) {
            let trailer = save.count > ramSize ? Array(save[ramSize...].prefix(16)) : []
            data += trailer + [UInt8](repeating: 0, count: 16 - trailer.count)
            notes.append(trailer.isEmpty ? String(localized: "Klokgegevens toegevoegd (16 bytes, leeg): de tijd in de game kan afwijken.")
                                         : String(localized: "Klokgegevens van de emulator overgenomen (16 bytes)."))
        } else if save.count > ramSize {
            notes.append(String(localized: "Extra emulatorgegevens na \(ramSize) bytes weggelaten."))
        }
        return data
    }

    public static func gb(save: [UInt8], rom: [UInt8], uniqueId: UInt32, shortTitle: String,
                          date: Date = Date()) throws -> Plan {
        var plan = Plan()
        try GbRom.checkRomSize(rom.count)
        let savDat = try gbSavDat(save, rom: rom, notes: &plan.notes)
        let backup = checkpointFolder(uniqueId: uniqueId, shortTitle: shortTitle, date: date)
        plan.files.append(File(sdPath: backup + "/sav.dat", data: savDat))
        plan.checkpointFolder = (backup as NSString).deletingLastPathComponent
        plan.steps = [
            Step("Start de game één keer", "Sla op in de game en sluit hem af. Zo bestaat de save op de 3DS."),
            Step("Open Checkpoint", "Kies de game in de lijst."),
            Step("Zet de backup terug", "Kies \"\((backup as NSString).lastPathComponent)\" en druk op Restore (Y)."),
            Step("Start de game", "Je save staat erin."),
        ]
        plan.notes.append(String(localized: "Experimenteel: getest op het formaat, nog niet op alle games."))
        return plan
    }

    // MARK: Checkpoint

    /// Checkpoint's folder for a title: "0x" + unique ID (5 hex digits) + " " + the English short
    /// title with .,!\/:?*"<>| replaced by spaces, then a backup folder of our own.
    public static func checkpointFolder(uniqueId: UInt32, shortTitle: String, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return checkpointTitleFolder(uniqueId: uniqueId, shortTitle: shortTitle) + "/CartForge \(formatter.string(from: date))"
    }

    /// Checkpoint's folder name for the title, as Checkpoint makes it from the HOME Menu title.
    public static func checkpointTitleFolder(uniqueId: UInt32, shortTitle: String) -> String {
        let title = shortTitle.precomposedStringWithCanonicalMapping
        let cleaned = String(title.prefix(0x40).map { ".,!\\/:?*\"<>|".contains($0) ? " " : $0 })
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return String(format: "/3ds/Checkpoint/saves/0x%05X ", uniqueId) + cleaned
    }

    /// Plain ASCII: "Pokémon" becomes "Pokemon".
    static func asciiName(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " " || $0 == "-") }
            .trimmingCharacters(in: .whitespaces)
    }

    /// Puts the plan's files on the SD card (over ftpd, on a mounted card, or in a folder the user
    /// picked as its root). A Checkpoint backup goes into the title's existing Checkpoint folder when
    /// there is one (found by unique ID), whatever Checkpoint named it. A file that is already there
    /// (a DS save) is first copied to the Mac; when it cannot be read, nothing is written.
    @discardableResult
    public static func put(_ plan: Plan, to access: SdAccess,
                           log: @escaping @Sendable (String) -> Void) async throws -> Plan {
        var placed = plan
        if let folder = plan.checkpointFolder {
            let root = (folder as NSString).deletingLastPathComponent
            let prefix = String((folder as NSString).lastPathComponent.prefix(8)).uppercased()  // "0xABCDE "
            if let existing = await existingCheckpointFolder(in: root, prefix: prefix, access: access),
               !existing.unicodeScalars.elementsEqual((folder as NSString).lastPathComponent.unicodeScalars) {
                let actual = "\(root)/\(existing)"
                log(String(localized: "Checkpoint-map van deze titel gevonden: \(existing)"))
                placed.files = plan.files.map { file in
                    file.sdPath.hasPrefix(folder + "/") ? File(sdPath: actual + file.sdPath.dropFirst(folder.count), data: file.data) : file
                }
                placed.checkpointFolder = actual
            }
        }
        let stamp = Self.backupStamp()
        for file in placed.files {
            if let backup = try await keepExisting(file, from: access, stamp: stamp) {
                placed.notes.append(String(localized: "De save die op de 3DS stond is bewaard in \(backup.path)."))
                log(String(localized: "Vorige save bewaard: \(backup.path)"))
            }
            try await access.put(file.data, at: file.sdPath, log: log)
        }
        return placed
    }

    /// Where saves that were on the 3DS go before they are overwritten.
    public static var overwrittenSavesFolder: URL {
        AppPaths.support.appendingPathComponent("Overwritten saves", isDirectory: true)
    }

    private static func backupStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    /// Copies the file already at `file.sdPath` to the Mac, unless there is none or it is the same.
    private static func keepExisting(_ file: File, from access: SdAccess, stamp: String) async throws -> URL? {
        let current: [UInt8]?
        do {
            current = try await access.getIfPresent(file.sdPath)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw InjectorError("De save die er al staat kon niet worden bewaard, dus er is niets overschreven: \(error.localizedDescription)")
        }
        guard let existing = current, !existing.isEmpty, existing != file.data else { return nil }
        let folder = overwrittenSavesFolder.appendingPathComponent(stamp, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((file.sdPath as NSString).lastPathComponent)
        try writeFile(existing, to: url)
        return url
    }

    // MARK: Back to the Mac

    public struct Pulled: Sendable {
        public var data: [UInt8]
        public var fileName: String
        public var notes: [String] = []
    }

    /// Fetches the game's current save from the SD card in emulator format.
    public static func pull(rom: RomInfo, uniqueId: UInt32, ndsSdPath: String, gbaSaveType: GbaSaveType?,
                            from access: SdAccess) async throws -> Pulled {
        let base = rom.url.deletingPathExtension().lastPathComponent
        switch rom.system {
        case .nds:
            if let problem = BuildJob.ndsSdPathProblem(ndsSdPath) { throw InjectorError(verbatim: problem) }
            let romPath = FtpUpload.remotePath(forSdPath: ndsSdPath)
            let folder = (romPath as NSString).deletingLastPathComponent
            let name = ((romPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let data = try await access.get("\(folder == "/" ? "" : folder)/saves/\(name).sav")
            return Pulled(data: data, fileName: base + ".sav", notes: [String(localized: "Uit saves/ naast de ROM (\(data.count) bytes).")])
        case .gba, .gb:
            let (folder, backup) = try await latestCheckpointBackup(uniqueId: uniqueId, access: access)
            var pulled: Pulled
            if rom.system == .gba {
                var data = try await access.get("\(folder)/\(backup)/00000001.sav")
                // Without a type the byte order of an EEPROM save would silently stay wrong.
                let type = try gbaSaveType ?? GbaSaveType.detect(readFile(rom.url))
                if type.rawValue <= GbaSaveType.eeprom64KLargeRom.rawValue {
                    for block in stride(from: 0, to: data.count - data.count % 8, by: 8) { data[block..<(block + 8)].reverse() }
                }
                pulled = Pulled(data: data, fileName: base + ".sav")
            } else {
                let data = try await access.get("\(folder)/\(backup)/sav.dat")
                pulled = Pulled(data: data, fileName: base + ".sav")
                if data.count % 0x400 == 16 {
                    pulled.data = Array(data.dropLast(16))
                    pulled.notes.append(String(localized: "Klokgegevens van de VC weggelaten; de emulator zet de klok opnieuw."))
                }
            }
            pulled.notes.insert(String(localized: "Uit Checkpoint-backup \"\(backup)\"."), at: 0)
            return pulled
        }
    }

    /// The Checkpoint folder for a unique ID ("0xABCDE …"). Checkpoint writes names with precomposed
    /// characters ("é" as one character); older CartForge versions could make a decomposed twin
    /// ("e" + accent), which macOS treats as equal but Checkpoint does not see. Prefer Checkpoint's.
    static func checkpointMatch(in names: [String], prefix: String) -> String? {
        let matches = names.filter { $0.uppercased().hasPrefix(prefix) }
        let precomposed = { (name: String) in
            name.unicodeScalars.elementsEqual(name.precomposedStringWithCanonicalMapping.unicodeScalars)
        }
        return matches.first(where: precomposed) ?? matches.first
    }

    /// The Checkpoint folder of a title on the SD card: among the folders for the unique ID, the one
    /// where Checkpoint itself made backups (it names the folder after the installed title, so an
    /// older build's title spelling decides), else Checkpoint's usual precomposed spelling.
    public static func existingCheckpointFolder(in root: String, prefix: String, access: SdAccess) async -> String? {
        let names = ((try? await access.list(root)) ?? []).filter { $0.uppercased().hasPrefix(prefix) }
        guard names.count > 1 else { return names.first }
        for name in names {
            let backups = (try? await access.list("\(root)/\(name)")) ?? []
            if backups.contains(where: { !$0.hasPrefix("CartForge ") && !$0.hasPrefix("NSUI ") && !$0.hasPrefix(".") }) {
                return name
            }
        }
        return checkpointMatch(in: names, prefix: prefix)
    }

    /// The title's Checkpoint folder and its newest backup (Checkpoint's own before ours).
    static func latestCheckpointBackup(uniqueId: UInt32, access: SdAccess) async throws -> (String, String) {
        let root = "/3ds/Checkpoint/saves"
        let prefix = String(format: "0x%05X ", uniqueId)
        let titles = try await access.listIfPresent(root)
        guard !titles.isEmpty, let titleFolder = await existingCheckpointFolder(in: root, prefix: prefix.uppercased(), access: access)
        else {
            throw InjectorError("Geen Checkpoint-backups voor deze titel. Maak eerst in Checkpoint een backup (Backup) van de game.")
        }
        let folder = "\(root)/\(titleFolder)"
        let backups = try await access.list(folder)
        // Ours start with "CartForge " (older versions: "NSUI "); Checkpoint's own backups come first.
        let own = backups.filter { !$0.hasPrefix("CartForge ") && !$0.hasPrefix("NSUI ") }.sorted()
        guard let backup = own.last ?? backups.sorted().last else {
            throw InjectorError("De Checkpoint-map van deze titel is leeg. Maak eerst een backup in Checkpoint.")
        }
        return (folder, backup)
    }
}
