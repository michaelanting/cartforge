import Foundation
import InjectorCore

let usage = """
Gebruik:
  injector build <rom> [-o out.cia] [--icon png] [--banner png] [--title "Titel"]
                       [--publisher "Uitgever"] [--uid 0xC1234] [--sd-path sd:/roms/nds/x.nds]
                       [--save auto|0..15] [--screen vc|bright|corrected]
                       [--ghosting off|light|default|strong|0-255] [--ips patch.ips]
                       [--sound banner.wav] [--art] [--banner-style cartridge|card|image] [--gb-mode] [--palette dmg|pocket|...]
                       [--no-dark-filter] [--no-motion-blur]
  injector info <rom>
  injector verify <file.cia>
  injector donor inspect <title.cia>   (layout of a Virtual Console title, without its contents)
  injector gba-template download|import <donor.cia>|remove|status
  injector gb-template import <donor.cia>|remove|status
  injector changelog-section <version> [CHANGELOG.md]   (release notes of one version)
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func value(after flag: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func run() async throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else { fail(usage) }
    switch command {
    case "info":
        guard args.count >= 2 else { fail(usage) }
        let info = try RomInfo.read(URL(fileURLWithPath: args[1]))
        print("Systeem:   \(info.system.label)")
        print("Gamecode:  \(info.gameCode)")
        print("Titel:     \(info.titleLines.joined(separator: " | "))")
        print("Intern:    \(info.internalTitle)")
        print(String(format: "Unique ID: 0x%05X", BuildJob.defaultUniqueId(for: info)))

    case "build":
        guard args.count >= 2 else { fail(usage) }
        let romURL = URL(fileURLWithPath: args[1])
        let info = try RomInfo.read(romURL)
        let output = value(after: "-o", in: args).map { URL(fileURLWithPath: $0) }
            ?? romURL.deletingLastPathComponent().appendingPathComponent(Builder.outputName(for: info.titleLines[0]))
        var job = BuildJob(rom: info, output: output)
        if let title = value(after: "--title", in: args) { job.titleLines[0] = title; job.titleLines[1] = title }
        if let publisher = value(after: "--publisher", in: args) { job.titleLines[2] = publisher }
        if let icon = value(after: "--icon", in: args) { job.iconImage = URL(fileURLWithPath: icon) }
        if let banner = value(after: "--banner", in: args) { job.bannerImage = URL(fileURLWithPath: banner) }
        if let sdPath = value(after: "--sd-path", in: args) { job.ndsSdPath = sdPath }
        if let ips = value(after: "--ips", in: args) { job.ipsPatch = URL(fileURLWithPath: ips) }
        if let sound = value(after: "--sound", in: args) { job.bannerSound = URL(fileURLWithPath: sound) }
        if let style = value(after: "--banner-style", in: args) {
            guard let parsed = BannerStyle(rawValue: style) else { fail("Ongeldige --banner-style: \(style)") }
            job.bannerStyle = parsed
        }
        if args.contains("--art"), let match = await ArtDatabase.lookup(info) {
            print("Herkend: \(match.name ?? "box art van GameTDB")")
            if job.bannerImage == nil { job.bannerImage = match.boxArt ?? match.titleScreen }
            job.iconArt = match.titleScreen ?? match.boxArt
        }
        if args.contains("--gb-mode") { job.gbOptions.forceDmg = true }
        if let palette = value(after: "--palette", in: args) {
            guard let preset = GbPalette.presets.first(where: { $0.id == palette }) else {
                fail("Onbekend palet: \(palette). Kies uit: \(GbPalette.presets.map(\.id).joined(separator: ", "))")
            }
            job.gbOptions.palette = preset
        }
        if args.contains("--no-dark-filter") { job.gbOptions.darkFilter = false }
        if args.contains("--no-motion-blur") { job.gbOptions.motionBlur = false }
        if let uid = value(after: "--uid", in: args) {
            guard let parsed = UInt32(uid.replacingOccurrences(of: "0x", with: ""), radix: 16) else {
                fail("Ongeldige --uid: \(uid)")
            }
            job.uniqueId = parsed
        }
        if let save = value(after: "--save", in: args), save != "auto" {
            guard let raw = Int(save), let type = GbaSaveType(rawValue: raw) else { fail("Ongeldig --save: \(save)") }
            job.gbaSaveType = type
        }
        if let screen = value(after: "--screen", in: args) {
            guard let parsed = GbaScreen(rawValue: screen) else { fail("Ongeldig --screen: \(screen)") }
            job.gbaScreen = parsed
        }
        if let ghosting = value(after: "--ghosting", in: args) {
            if let parsed = GbaGhosting(rawValue: ghosting) {
                job.gbaGhosting = parsed.value
            } else if let value = UInt8(ghosting) {
                job.gbaGhosting = value
            } else {
                fail("Ongeldig --ghosting: \(ghosting)")
            }
        }
        let url = try await Builder.build(job) { print($0) }
        print(url.path)

    case "preview":
        // Writes the banner and icon PNGs the build would use, for checking art.
        guard args.count >= 3 else { fail("injector preview <rom> <out-folder> [--art] [--banner-style s]") }
        let info = try RomInfo.read(URL(fileURLWithPath: args[1]))
        let out = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var art: URL?, iconArt: URL?
        if args.contains("--art"), let match = await ArtDatabase.lookup(info) {
            print("Herkend: \(match.name ?? "box art van GameTDB")")
            art = match.boxArt ?? match.titleScreen
            iconArt = match.titleScreen ?? match.boxArt
        }
        let style = value(after: "--banner-style", in: args).flatMap(BannerStyle.init) ?? .cartridge
        let romIcon = info.system == .nds ? try? NdsRom.icon(info.url) : nil
        let icon = try Art.renderIcon(system: info.system, title: info.titleLines[0], custom: nil, romIcon: romIcon, art: iconArt)
        let banner = try Art.renderBanner(style: style, system: info.system, isColor: info.isColor,
                                          title: info.titleLines[0], art: art, icon: icon,
                                          textLines: BuildJob.bannerTextLines(rom: info, titleLines: info.titleLines))
        try Art.pngData(icon).write(to: out.appendingPathComponent("icon.png"))
        try Art.pngData(banner).write(to: out.appendingPathComponent("banner.png"))
        print(out.path)

    case "banner-template":
        // injector banner-template import <donor> gb|gba|nds | show gb|gba|nds <out-folder> | remove gb|gba|nds
        guard args.count >= 3, let system = GameSystem(rawValue: args[args[1] == "import" ? 3 : 2]) ?? GameSystem(rawValue: args.last!)
        else { fail("injector banner-template import <donor> gb|gba|nds | show <system> <out> | remove <system>") }
        switch args[1] {
        case "import":
            let template = try BannerTemplate.importDonor(URL(fileURLWithPath: args[2]), for: system)
            print("Geïmporteerd. Texturen: " + template.cgfx.textures.map { "\($0.name) \($0.width)x\($0.height) \($0.format)" }
                .joined(separator: ", "))
            print("Art in \(template.config.art.texture); tekst: \(template.config.text?.texture ?? "geen")")
        case "show":
            guard let template = BannerTemplate.load(for: system), args.count >= 4 else { fail("Geen template voor \(system).") }
            let out = URL(fileURLWithPath: args[3], isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let art = value(after: "--art", in: args).map { URL(fileURLWithPath: $0) }
            let model = try Cgfx(template.build(art: art.map(Art.loadImage), title: "Test Game", year: "2001"))
            for texture in model.textures {
                let rgba = try model.decode(texture)
                try Art.pngData(BannerTemplate.image(rgba, width: texture.width, height: texture.height))
                    .write(to: out.appendingPathComponent("\(texture.name).png"))
            }
            print(out.path)
        case "remove":
            try BannerTemplate.remove(for: system)
        default:
            fail("Onbekend: \(args[1])")
        }

    case "fbi-install":
        // injector fbi-install <file.cia>... --host 192.168.1.42 [--port 5000]
        let files = args.dropFirst().prefix { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
        guard !files.isEmpty, let host = value(after: "--host", in: args) else {
            fail("injector fbi-install <file.cia>... --host <3DS-IP> [--port 5000]")
        }
        let port = value(after: "--port", in: args).flatMap(UInt16.init) ?? 5000
        try await FbiInstall.install(files, host: host, port: port) { print($0) }

    case "forwarder-pack":
        // injector forwarder-pack <sd-root-folder>  |  forwarder-pack --host 192.168.1.42 [--port 5000]
        let access: SdAccess
        if let host = value(after: "--host", in: args) {
            access = FtpAccess(target: FtpUpload.Target(host: host, port: value(after: "--port", in: args).flatMap(Int.init) ?? 5000))
        } else if args.count >= 2 {
            access = SdCardAccess(root: URL(fileURLWithPath: args[1], isDirectory: true))
        } else {
            fail("injector forwarder-pack <sd-root> | --host <3DS-IP>")
        }
        try await ForwarderPack.install(to: access) { print($0) }

    case "installed":
        // injector installed --host 192.168.1.42 [--port 5000] | installed <sd-root>
        let access: SdAccess
        if let host = value(after: "--host", in: args) {
            access = FtpAccess(target: FtpUpload.Target(host: host, port: value(after: "--port", in: args).flatMap(Int.init) ?? 5000))
        } else if args.count >= 2 {
            access = SdCardAccess(root: URL(fileURLWithPath: args[1], isDirectory: true))
        } else {
            fail("injector installed --host <3DS-IP> | installed <sd-root>")
        }
        let ids = try await InstalledTitles.uniqueIds(on: access).sorted()
        print("\(ids.count) titels:", ids.map { String(format: "0x%05X", $0) }.joined(separator: " "))

    case "checkpoint-folder":
        // injector checkpoint-folder <unique ID hex> --host 192.168.1.42
        guard args.count >= 2, let id = UInt32(args[1].replacingOccurrences(of: "0x", with: ""), radix: 16),
              let host = value(after: "--host", in: args) else { fail("injector checkpoint-folder <ID> --host <3DS-IP>") }
        let access = FtpAccess(target: FtpUpload.Target(host: host, port: 5000))
        let folder = await SaveTransfer.existingCheckpointFolder(in: "/3ds/Checkpoint/saves", prefix: String(format: "0X%05X ", id),
                                                         access: access)
        print(folder.map { "\($0)  [\($0.unicodeScalars.map { String(format: "%X", $0.value) }.joined(separator: " "))]" } ?? "geen")

    case "find-3ds":
        let found = await Discovery.findFtpd()
        if found.isEmpty { print("Geen 3DS met ftpd gevonden.") }
        for result in found { print("\(result.host)  \(result.greeting)") }

    case "donor":
        guard args.count >= 3, args[1] == "inspect" else { fail(usage) }
        print(try DonorInspector.report(URL(fileURLWithPath: args[2])))

    case "changelog-section":
        guard args.count >= 2 else { fail(usage) }
        let file = URL(fileURLWithPath: args.count >= 3 ? args[2] : "CHANGELOG.md")
        guard let notes = Changelog.section(version: args[1], in: try String(contentsOf: file, encoding: .utf8)) else {
            fail("CHANGELOG.md has no entries under \"## [\(args[1])]\". Add them before tagging the release.")
        }
        print(notes)

    case "verify":
        guard args.count >= 2 else { fail(usage) }
        let report = try CiaVerifier.verify(URL(fileURLWithPath: args[1]))
        print(report.lines.joined(separator: "\n"))
        if !report.ok { exit(2) }

    case "gba-template":
        switch args.dropFirst().first {
        case "download": try await GbaTemplate.download(); print("GBA-template gedownload.")
        case "import":
            guard args.count >= 3 else { fail(usage) }
            try GbaTemplate.importDonor(URL(fileURLWithPath: args[2])); print("GBA-donor geïmporteerd.")
        case "remove": try GbaTemplate.remove(); print("GBA-template verwijderd.")
        default: print(GbaTemplate.isInstalled() ? "geïnstalleerd" : "niet geïnstalleerd")
        }

    case "gb-template":
        switch args.dropFirst().first {
        case "import":
            guard args.count >= 3 else { fail(usage) }
            try GbVcTemplate.importDonor(URL(fileURLWithPath: args[2])); print("GB/GBC-donor geïmporteerd.")
        case "remove": try GbVcTemplate.remove(); print("GB/GBC-template verwijderd.")
        default: print(GbVcTemplate.isInstalled() ? "geïnstalleerd" : "niet geïnstalleerd")
        }

    default:
        fail(usage)
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
do {
    try await run()
} catch {
    fail("Fout: \(error.localizedDescription)")
}
