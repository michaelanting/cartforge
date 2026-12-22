import CoreGraphics
import Foundation

/// Everything needed to turn one ROM into a CIA.
public struct BuildJob: Sendable {
    public var rom: RomInfo
    /// Short title, long title, publisher, as shown on the HOME Menu.
    public var titleLines: [String]
    public var uniqueId: UInt32
    /// The user's own icon image; else the DS ROM icon, `iconArt`, or a generated icon.
    public var iconImage: URL?
    /// Art for the icon when there is no own image and no DS ROM icon (e.g. a title screen).
    public var iconArt: URL?
    /// Box art, title screen or own image: the cartridge label, or the whole banner for `.image`.
    public var bannerImage: URL?
    public var bannerStyle: BannerStyle = .cartridge
    /// Output .cia file.
    public var output: URL
    // GBA
    public var gbaSaveType: GbaSaveType?  // nil = detect
    public var gbaScreen: GbaScreen = .vc
    /// LCD ghosting blend, 0-254 (lower blends more of the previous frame) or 255 for none.
    public var gbaGhosting: UInt8 = GbaGhosting.default.value
    // GB/GBC
    public var gbOptions = GbOptions()
    /// Shell colour of the 3D banner's console; nil keeps the donor's.
    public var bodyColor: ColorRGB?
    /// The border shown with SELECT or START.
    public var border: BorderChoice = .original
    // NDS: where the ROM sits on the SD card, e.g. sd:/roms/nds/game.nds.
    public var ndsSdPath: String = ""
    // All systems
    /// IPS, BPS or UPS patch applied to the ROM before it is injected (GB/GBC and GBA).
    public var ipsPatch: URL?
    /// WAV or OGG played with the banner; the system's default when nil.
    public var bannerSound: URL?

    public init(rom: RomInfo, output: URL) {
        self.rom = rom
        self.titleLines = rom.titleLines
        self.uniqueId = BuildJob.defaultUniqueId(for: rom)
        self.output = output
        if rom.system == .nds { ndsSdPath = "sd:/roms/nds/\(rom.url.lastPathComponent)" }
    }

    /// The lines for the DS-style banner: the ROM's own banner lines while the title is unchanged,
    /// else the (long) title and the publisher.
    public var bannerTextLines: [String] {
        BuildJob.bannerTextLines(rom: rom, titleLines: titleLines)
    }

    public static func bannerTextLines(rom: RomInfo, titleLines: [String]) -> [String] {
        if !rom.bannerLines.isEmpty, titleLines.first == rom.titleLines.first { return rom.bannerLines }
        let long = titleLines.count > 1 && !titleLines[1].isEmpty ? titleLines[1] : titleLines.first ?? ""
        let publisher = titleLines.count > 2 ? titleLines[2] : ""
        return [long] + (publisher.isEmpty ? [] : [publisher])
    }

    /// A stable ID per game, so a rebuild updates the installed title instead of adding one.
    /// DS forwarders use YANBF's range 0xFF400-0xFF7FF; VC titles 0xC0000-0xFF3FF.
    public static func defaultUniqueId(for rom: RomInfo) -> UInt32 {
        let seed = Array("\(rom.system.rawValue):\(rom.gameCode):\(rom.url.lastPathComponent)".utf8).sha256
        let value = UInt32(seed[0]) << 16 | UInt32(seed[1]) << 8 | UInt32(seed[2])
        return rom.system == .nds ? 0xFF400 + value % 0x400 : 0xC0000 + value % 0x3F400
    }

    public static func validUniqueIdRange(for system: GameSystem) -> ClosedRange<UInt32> {
        system == .nds ? 0xFF400...0xFF7FF : 0xC0000...0xFF3FF
    }

    /// What is wrong with a DS game's SD path, or nil when the forwarder can use it. The UI, "ROM on SD"
    /// and the build all use this, so a path that passes here also builds and copies.
    public static func ndsSdPathProblem(_ path: String) -> String? {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = path.lowercased()
        guard lower.hasPrefix("sd:/"), lower.hasSuffix(".nds") || lower.hasSuffix(".dsi"),
              path.count > "sd:/.nds".count else {
            return String(localized: "Het SD-pad moet beginnen met sd:/ en eindigen op .nds, bijvoorbeeld sd:/roms/nds/game.nds.")
        }
        if path.split(separator: "/").contains("..") {
            return String(localized: "Het SD-pad mag geen .. bevatten.")
        }
        return nil
    }
}

public enum Builder {
    /// SMDH title languages in bannertool's flag prefixes.
    private static let smdhPrefixes = ["", "j", "f", "g", "i", "s", "sc", "k"]

    /// Builds the CIA and returns its location. `log` receives progress lines.
    public static func build(_ job: BuildJob, log: @escaping @Sendable (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        let folder = AppPaths.jobs.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let system = job.rom.system
        let title = job.titleLines.first.flatMap { $0.isEmpty ? nil : $0 } ?? job.rom.internalTitle

        log(String(localized: "Icoon maken…"))
        let icon = try Art.renderIcon(system: system, title: title, custom: job.iconImage,
                                      romIcon: system == .nds ? try? NdsRom.icon(job.rom.url) : nil,
                                      art: job.iconArt)
        try Art.pngData(icon).write(to: folder.appendingPathComponent("icon.png"))

        log(String(localized: "SMDH maken…"))
        // Precomposed characters: the 3DS font has "é" but no combining accent ("e" + "´" shows "e?").
        var lines = job.titleLines.map(\.precomposedStringWithCanonicalMapping) + ["", "", ""]
        lines[0] = String((lines[0].isEmpty ? title : lines[0]).prefix(63))
        lines[1] = String((lines[1].isEmpty ? lines[0] : lines[1]).prefix(127))
        lines[2] = String(lines[2].prefix(63))
        var smdhArguments = ["makesmdh", "-i", "icon.png"]
        for prefix in smdhPrefixes {
            smdhArguments += ["-\(prefix)s", lines[0], "-\(prefix)l", lines[1], "-\(prefix)p", lines[2]]
        }
        try await Tools.run("bannertool", smdhArguments + ["-o", "output.smdh"], in: folder)

        log(String(localized: "Banner maken…"))
        var imageArguments: [String]
        let template3D = job.bannerStyle == .model3D ? BannerTemplate.load(for: system) : nil
        if let template3D {
            // The 3D model with the label art (DS without art: its own icon) and the title.
            let art = try job.bannerImage.map(Art.loadImage) ?? (system == .nds ? icon : nil)
            let second = job.titleLines.count > 2 && !job.titleLines[2].isEmpty ? job.titleLines[2] : nil
            try writeFile(template3D.build(art: art, title: title, year: second, body: job.bodyColor),
                          to: folder.appendingPathComponent("banner.cgfx"))
            imageArguments = ["-ci", "banner.cgfx"]
            log(String(localized: "3D-banner: model met \(template3D.config.art.texture)"))
        } else {
            if job.bannerStyle == .model3D { log(String(localized: "Geen 3D-model voor dit systeem; cartridge-banner gebruikt.")) }
            let style: BannerStyle = job.bannerStyle == .model3D ? .cartridge : job.bannerStyle
            let banner = try Art.renderBanner(style: style, system: system, isColor: job.rom.isColor,
                                              title: title, art: job.bannerImage, icon: icon,
                                              textLines: job.bannerTextLines)
            try Art.pngData(banner).write(to: folder.appendingPathComponent("banner.png"))
            imageArguments = ["-i", "banner.png"]
        }
        var soundArguments: [String]
        if let custom = job.bannerSound {
            let soundName = "sound." + (custom.pathExtension.lowercased() == "ogg" ? "ogg" : "wav")
            try fm.copyItem(at: custom, to: folder.appendingPathComponent(soundName))
            log(String(localized: "Bannergeluid: \(custom.lastPathComponent)"))
            soundArguments = ["-a", soundName]
        } else if let cwav = template3D?.cwav {
            try writeFile(cwav, to: folder.appendingPathComponent("sound.bcwav"))
            soundArguments = ["-ca", "sound.bcwav"]
        } else if system == .nds {
            try fm.copyItem(at: Tools.directory().appendingPathComponent("nds/dsboot.wav"),
                            to: folder.appendingPathComponent("sound.wav"))
            soundArguments = ["-a", "sound.wav"]
        } else {
            try writeFile(SilentWav.data(), to: folder.appendingPathComponent("sound.wav"))
            soundArguments = ["-a", "sound.wav"]
        }
        try await Tools.run("bannertool", ["makebanner"] + imageArguments + soundArguments + ["-o", "banner.bin"],
                            in: folder)
        let bannerBin = try readFile(folder.appendingPathComponent("banner.bin"))
        let smdh = try readFile(folder.appendingPathComponent("output.smdh"))

        let titleId = Ncch.titleId(uniqueId: job.uniqueId)
        let productCode = "CTR-H-\(sanitizedCode(job.rom.gameCode))"
        log(String(format: "Title ID %016llX, product code %@", titleId, productCode))

        switch system {
        case .gba:
            let template = try await GbaTemplate.ensure(at: AppPaths.gbaTemplate, log: log)
            let rom = try loadRom(job, log: log)
            try GbaFooter.checkRomSize(rom.count)
            if !GbaFooter.headerValid(rom) {
                log(String(localized: "Let op: de checksum van de ROM-header klopt niet (corrupte ROM of ROM-hack)."))
            }
            let saveType = job.gbaSaveType ?? GbaSaveType.detect(rom)
            log(String(localized: "Save-type: \(saveType.label); scherm: \(job.gbaScreen.label); ghosting: \(job.gbaGhosting)"))
            let cxi = try gbaCxi(rom: rom, saveType: saveType, screen: job.gbaScreen, ghosting: job.gbaGhosting,
                                 banner: bannerBin, smdh: smdh, template: template, uniqueId: job.uniqueId,
                                 gameCode: job.rom.gameCode)
            try await wrapCxi(cxi, in: folder, log: log)

        case .gb:
            let template = try GbVcTemplate.load(from: AppPaths.gbTemplate)
            var rom = try loadRom(job, log: log)
            if job.gbOptions.forceDmg {
                let forced = GbRom.forcingDmg(rom)
                log(forced == rom ? String(localized: "GB-modus: niet mogelijk, deze game draait alleen op een GBC.") : String(localized: "GB-modus: aan"))
                rom = forced
            }
            try GbRom.checkRomSize(rom.count)
            if !GbRom.headerValid(rom) {
                log(String(localized: "Let op: de checksum van de ROM-header klopt niet (corrupte ROM of ROM-hack)."))
            }
            let ramSize = GbRom.ramSize(rom)
            log(String(localized: "Cartridge-RAM: \(ramSize) bytes; savedata: \(gbSaveDataSize(template.exheader, ramSize: ramSize)) bytes"))
            if let palette = job.gbOptions.palette { log(String(localized: "Palet: \(palette.name)")) }
            var face: [UInt8]?
            if job.border != .original {
                if let donorFace = template.files[Border.facePath] {
                    face = try Border.face(job.border, donor: donorFace)
                    log(String(localized: "Rand: eigen rand in plaats van die van de donor"))
                } else {
                    log(String(localized: "Deze donor heeft geen rand; de rand blijft zoals hij is."))
                }
            }
            let cxi = try gbCxi(rom: rom, banner: bannerBin, smdh: smdh, template: template,
                                uniqueId: job.uniqueId, gameCode: job.rom.gameCode, options: job.gbOptions, face: face)
            try await wrapCxi(cxi, in: folder, log: log)

        case .nds:
            let sdPath = job.ndsSdPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if let problem = BuildJob.ndsSdPathProblem(sdPath) { throw InjectorError(verbatim: problem) }
            log(String(localized: "ROM-pad op SD: \(sdPath)"))
            let tools = try Tools.directory()
            for name in ["forwarder.elf", "build-cia.rsf"] {
                try fm.copyItem(at: tools.appendingPathComponent("nds/\(name)"),
                                to: folder.appendingPathComponent(name))
            }
            let romfs = folder.appendingPathComponent("romfs", isDirectory: true)
            try fm.createDirectory(at: romfs, withIntermediateDirectories: true)
            // forwarder.elf copies this to sd:/_nds/ntr-forwarder/path.txt; no trailing newline.
            try writeFile(Array(sdPath.utf8), to: romfs.appendingPathComponent("path.txt"))
            log(String(localized: "makerom draaien…"))
            try await Tools.run("makerom", [
                "-f", "cia", "-target", "t", "-exefslogo", "-rsf", "build-cia.rsf", "-elf", "forwarder.elf",
                "-banner", "banner.bin", "-icon", "output.smdh", "-DAPP_ROMFS=romfs",
                "-major", "1", "-minor", "6", "-micro", "3", "-DAPP_VERSION_MAJOR=1", "-o", "build.cia",
                "-DAPP_PRODUCT_CODE=\(productCode)", "-DAPP_TITLE=\(shortTitle(title, fallback: job.rom.gameCode))",
                "-DAPP_UNIQUE_ID=\(job.uniqueId)",
            ], in: folder)
        }

        let built = folder.appendingPathComponent("build.cia")
        try fm.createDirectory(at: job.output.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: job.output.path) { try fm.removeItem(at: job.output) }
        try fm.moveItem(at: built, to: job.output)
        IdRegistry.record(job.rom, id: job.uniqueId)
        log(String(localized: "Klaar: \(job.output.path)"))
        return job.output
    }

    /// The GBA VC CXI: the ROM plus AGB_FIRM footer as ExeFS .code, banner, SMDH and template.
    static func gbaCxi(rom: [UInt8], saveType: GbaSaveType, screen: GbaScreen, ghosting: UInt8,
                       banner: [UInt8], smdh: [UInt8], template: GbaTemplate, uniqueId: UInt32,
                       gameCode: String) throws -> [UInt8] {
        let titleId = Ncch.titleId(uniqueId: uniqueId)
        let code = try GbaFooter.buildCode(rom: rom, saveType: saveType, screen: screen, ghosting: ghosting)
        let exheader = try Ncch.patchExheader(template.exheader, titleId: titleId, appTitle: sanitizedCode(gameCode),
                                              saveDataSize: UInt64(saveType.sdSaveSize))
        let exefs = try Ncch.buildExefs([(".code", code), ("banner", banner), ("icon", smdh), ("logo", template.logo)])
        return try Ncch.buildNcch(titleId: titleId, productCode: "CTR-H-\(sanitizedCode(gameCode))",
                                  exheader: exheader, exefs: exefs, romFs: template.romFs)
    }

    /// The GB/GBC VC CXI: the donor's emulator and RomFS with this ROM in place of its game.
    static func gbCxi(rom: [UInt8], banner: [UInt8], smdh: [UInt8], template: GbVcTemplate, uniqueId: UInt32,
                      gameCode: String, options: GbOptions = GbOptions(), face: [UInt8]? = nil) throws -> [UInt8] {
        let titleId = Ncch.titleId(uniqueId: uniqueId)
        var files = template.files
        files[template.romName] = rom
        // Only a face of the same layout replaces the donor's; Border.face builds it from the donor's.
        if let face, let donorFace = files[Border.facePath], face.count == donorFace.count {
            files[Border.facePath] = face
        }
        if options.changesConfig, let config = files["/config.ini"] {
            files["/config.ini"] = VcConfig.apply(options, to: config)
        }
        // A game without patches; Pokémon titles ship link-cable patches that fit only them.
        let patchName = "/" + (template.romName as NSString).lastPathComponent + ".patch"
        files[patchName] = Array(";Format Sample\r\n;no patches for this game\r\n".utf8)
        let saveSize = gbSaveDataSize(template.exheader, ramSize: GbRom.ramSize(rom))
        let exheader = try Ncch.patchExheader(template.exheader, titleId: titleId, appTitle: sanitizedCode(gameCode),
                                              saveDataSize: saveSize)
        let exefs = try Ncch.buildExefs([(".code", template.code), ("banner", banner), ("icon", smdh),
                                         ("logo", template.logo)])
        return try Ncch.buildNcch(titleId: titleId, productCode: "CTR-H-\(sanitizedCode(gameCode))",
                                  exheader: exheader, exefs: exefs, romFs: try RomFs.build(files))
    }

    /// The ROM with the job's patch (IPS, BPS or UPS) applied.
    private static func loadRom(_ job: BuildJob, log: (String) -> Void) throws -> [UInt8] {
        let rom = try readFile(job.rom.url)
        guard let patch = job.ipsPatch else { return rom }
        log(String(localized: "Patch toepassen: \(patch.lastPathComponent)"))
        return try RomPatch.apply(readFile(patch), to: rom)
    }

    private static func wrapCxi(_ cxi: [UInt8], in folder: URL, log: (String) -> Void) async throws {
        try writeFile(cxi, to: folder.appendingPathComponent("forwarder.cxi"))
        log(String(localized: "makerom draaien…"))
        try await Tools.run("makerom", ["-f", "cia", "-ignoresign", "-target", "t",
                                        "-content", "forwarder.cxi:0:0", "-o", "build.cia"], in: folder)
    }

    /// The donor's save data size, doubled until the cartridge RAM fits twice plus overhead.
    static func gbSaveDataSize(_ exheader: [UInt8], ramSize: Int) -> UInt64 {
        var size = exheader.u64(0x1C0)
        let needed = 2 * UInt64(ramSize) + 0x1000
        if size == 0 { size = 0x1000 }
        while size < needed { size *= 2 }
        return size
    }

    /// Four uppercase letters or digits for product codes and exheader names.
    public static func sanitizedCode(_ code: String) -> String {
        let clean = code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return clean.isEmpty ? "HBRW" : String(clean.prefix(4))
    }

    /// makerom's BasicInfo Title: at most 8 plain characters.
    static func shortTitle(_ title: String, fallback: String) -> String {
        let clean = title.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return clean.isEmpty ? sanitizedCode(fallback) : String(clean.prefix(8))
    }

    /// A file name for the CIA in plain ASCII, e.g. "Pokemon Crystal.cia": 3DS tools such as
    /// GodMode9 show other characters as "?".
    public static func outputName(for title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let clean = folded.filter { $0.isASCII && !"/:\\?%*|\"<>".contains($0) && !$0.isNewline }
            .trimmingCharacters(in: .whitespaces)
        return (clean.isEmpty ? "game" : clean) + ".cia"
    }

    /// `outputName`, with the unique ID added when the title alone is not a usable name: nothing
    /// was left of it (e.g. a Japanese title), or another project has the same title. Every game in
    /// such a group gets the ID, so the name does not depend on the order of the list.
    public static func outputName(for title: String, uniqueId: UInt32?, sharedWithOthers: Bool) -> String {
        let plain = outputName(for: title)
        guard let uniqueId, sharedWithOthers || plain == "game.cia" else { return plain }
        return String(plain.dropLast(4)) + String(format: " [%05X].cia", uniqueId)
    }
}
