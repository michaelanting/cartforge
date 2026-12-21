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

    public struct Plan: Sendable {
        public var files: [File] = []
        /// What the conversion did, for the log.
        public var notes: [String] = []
        /// What the user still does on the 3DS.
        public var steps: [String] = []
    }

    // MARK: NDS

    /// DeSmuME .dsv files end with a 122-byte footer that ends in this marker.
    private static let desmumeMarker = Array("|-DESMUME SAVE-|".utf8)

    public static func nds(save: [UInt8], romSdPath: String) throws -> Plan {
        var plan = Plan()
        var data = save
        if data.count > 122, Array(data.suffix(desmumeMarker.count)) == desmumeMarker {
            data.removeLast(122)
            plan.notes.append("DeSmuME-footer verwijderd (122 bytes).")
        }
        guard !data.isEmpty else { throw InjectorError("De save is leeg.") }
        let romPath = FtpUpload.remotePath(forSdPath: romSdPath)
        let folder = (romPath as NSString).deletingLastPathComponent
        let base = ((romPath as NSString).lastPathComponent as NSString).deletingPathExtension
        plan.files.append(File(sdPath: "\(folder == "/" ? "" : folder)/saves/\(base).sav", data: data))
        plan.notes.append("Save: \(data.count) bytes.")
        plan.steps = ["Start de game niet terwijl de save wordt gekopieerd. Daarna gewoon starten: de forwarder gebruikt hem meteen."]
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
            notes.append("RTC-gegevens van de emulator verwijderd (16 bytes); de 3DS houdt de klok zelf bij.")
        }
        if data.count < size {
            notes.append("Aangevuld van \(data.count) naar \(size) bytes.")
            data += [UInt8](repeating: 0xFF, count: size - data.count)
        } else if data.count > size {
            notes.append("Ingekort van \(data.count) naar \(size) bytes (\(saveType.label)).")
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
            plan.notes.append("EEPROM-save: bytevolgorde per 8 bytes omgedraaid voor Checkpoint.")
        }
        let backup = checkpointFolder(uniqueId: uniqueId, shortTitle: shortTitle, date: date)
        plan.files.append(File(sdPath: backup + "/00000001.sav", data: checkpoint))
        let gm9Name = sanitize(shortTitle).isEmpty ? "gba" : sanitize(shortTitle)
        plan.files.append(File(sdPath: "/gm9/in/\(gm9Name).sav", data: raw))
        plan.steps = [
            "Start de game één keer, sla op in de game en sluit hem af.",
            "Open Checkpoint (versie 5 of nieuwer), kies de game en zet de backup \"\((backup as NSString).lastPathComponent)\" terug (Restore).",
            "Lukt dat niet: start de game, herstart in GodMode9, kopieer sd:/gm9/in/\(gm9Name).sav naar het klembord (Y), open [S:] SYSNAND VIRTUAL → agbsave.bin → AGBSAVE options… → Inject GBA VC save.",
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
            notes.append("Aangevuld van \(data.count) naar \(ramSize) bytes.")
            data += [UInt8](repeating: 0, count: ramSize - data.count)
        }
        if hasRtc(rom) {
            let trailer = save.count > ramSize ? Array(save[ramSize...].prefix(16)) : []
            data += trailer + [UInt8](repeating: 0, count: 16 - trailer.count)
            notes.append(trailer.isEmpty ? "Klokgegevens toegevoegd (16 bytes, leeg): de tijd in de game kan afwijken."
                                         : "Klokgegevens van de emulator overgenomen (16 bytes).")
        } else if save.count > ramSize {
            notes.append("Extra emulatorgegevens na \(ramSize) bytes weggelaten.")
        }
        return data
    }

    public static func gb(save: [UInt8], rom: [UInt8], uniqueId: UInt32, shortTitle: String,
                          date: Date = Date()) throws -> Plan {
        var plan = Plan()
        let savDat = try gbSavDat(save, rom: rom, notes: &plan.notes)
        let backup = checkpointFolder(uniqueId: uniqueId, shortTitle: shortTitle, date: date)
        plan.files.append(File(sdPath: backup + "/sav.dat", data: savDat))
        plan.steps = [
            "Start de game één keer, sla op in de game en sluit hem af.",
            "Open Checkpoint, kies de game en zet de backup \"\((backup as NSString).lastPathComponent)\" terug (Restore).",
        ]
        plan.notes.append("Experimenteel: getest op het formaat, nog niet op alle games.")
        return plan
    }

    // MARK: Checkpoint

    /// Checkpoint's folder for a title: "0x" + unique ID (5 hex digits) + " " + the English short
    /// title with .,!\/:?*"<>| replaced by spaces, then a backup folder of our own.
    public static func checkpointFolder(uniqueId: UInt32, shortTitle: String, date: Date) -> String {
        let cleaned = String(shortTitle.prefix(0x40).map { ".,!\\/:?*\"<>|".contains($0) ? " " : $0 })
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return String(format: "/3ds/Checkpoint/saves/0x%05X ", uniqueId) + cleaned
            + "/NSUI \(formatter.string(from: date))"
    }

    private static func sanitize(_ name: String) -> String {
        name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.trimmingCharacters(in: .whitespaces)
    }

    /// Writes the plan's files under `folder` (as if it were the SD card root).
    public static func export(_ plan: Plan, to folder: URL) throws {
        for file in plan.files {
            let url = folder.appendingPathComponent(String(file.sdPath.dropFirst()))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeFile(file.data, to: url)
        }
    }

    /// Uploads the plan's files to the 3DS.
    public static func upload(_ plan: Plan, target: FtpUpload.Target, log: @escaping @Sendable (String) -> Void) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        for (index, file) in plan.files.enumerated() {
            let local = temp.appendingPathComponent("\(index).bin")
            try writeFile(file.data, to: local)
            try await FtpUpload.upload(local, to: file.sdPath, target: target, log: log)
        }
    }
}
