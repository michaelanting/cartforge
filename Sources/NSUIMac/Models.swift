import AppKit
import InjectorCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

// SwiftUI's @State is a macro whose plugin ships only with Xcode. The app keeps its state in
// @Observable models instead, so it also builds with just the Command Line Tools.

/// Which downloaded picture to use for the cartridge label or the icon.
enum ArtChoice: String, CaseIterable, Identifiable {
    case boxArt, titleScreen, snapshot, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .boxArt: "Box art"
        case .titleScreen: "Titelscherm"
        case .snapshot: "In-game"
        case .none: "Geen"
        }
    }
}

struct SaveResult {
    var ok: Bool
    var message: String
    var notes: [String] = []
    var steps: [String] = []
}

/// 3D banner models per system, read once; Settings resets it after an import.
@MainActor
enum BannerTemplates {
    private static var cache: [GameSystem: BannerTemplate?] = [:]
    private static var models: [GameSystem: CgfxModel?] = [:]

    /// The template's geometry for the 3D preview, parsed once.
    static func model(_ system: GameSystem) -> CgfxModel? {
        if let cached = models[system] { return cached }
        let model = get(system).flatMap { try? CgfxModel.parse($0.cgfx.data) }
        models[system] = model
        return model
    }

    static func get(_ system: GameSystem) -> BannerTemplate? {
        if let cached = cache[system] { return cached }
        let template = BannerTemplate.load(for: system)
        cache[system] = template
        return template
    }

    static func reset() {
        cache = [:]
        models = [:]
    }
}

/// One ROM in the queue with everything the user can set for it.
@MainActor
@Observable
final class GameItem: Identifiable {
    enum Status: Equatable {
        case idle, building, uploading, done(URL), failed(String)
    }

    let id = UUID()
    let rom: RomInfo
    var shortTitle: String { didSet { refreshPreviews() } }
    var longTitle: String
    var publisher: String
    var uniqueIdText: String
    var iconImage: URL? { didSet { refreshPreviews() } }
    var bannerImage: URL? { didSet { refreshPreviews() } }
    var bannerSound: URL?
    var ipsPatch: URL?
    // GBA
    var gbaSave: GbaSaveType?
    var detectedSave: GbaSaveType?
    var gbaScreen: GbaScreen = .vc
    var gbaGhosting: Double = Double(GbaGhosting.default.value)
    // GB/GBC
    var gbOptions = GbOptions()
    let canForceDmg: Bool
    // NDS
    var ndsSdPath: String
    // Look
    var bannerStyle: BannerStyle = .cartridge { didSet { refreshPreviews() } }
    /// For the 3D style the preview is the model's texture, not a 256x128 banner.
    var previewIsTexture = false
    /// The model with this game's art, for the rotating 3D preview.
    var preview3D: BannerPreview?
    var labelArt: ArtChoice = .boxArt { didSet { refreshPreviews() } }
    /// For GB/GBA: which downloaded picture becomes the icon. DS games use their own icon.
    var iconArt: ArtChoice = .titleScreen { didSet { refreshPreviews() } }
    var match: ArtDatabase.Match? { didSet { refreshPreviews() } }
    // Save import
    var emulatorSave: URL?
    var saveResult: SaveResult?
    var savingBusy = false
    var lookingUp = false
    var lookupDone = false

    var status: Status = .idle
    var log: [String] = []
    var iconPreview: NSImage?
    var bannerPreview: NSImage?
    var previewError: String?

    init(rom: RomInfo) {
        self.rom = rom
        shortTitle = rom.titleLines[0]
        longTitle = rom.titleLines[1]
        publisher = rom.titleLines[2]
        uniqueIdText = String(format: "%05X", BuildJob.defaultUniqueId(for: rom))
        ndsSdPath = rom.system == .nds ? "sd:/roms/nds/\(rom.url.lastPathComponent)" : ""
        canForceDmg = rom.system == .gb && GbRom.canForceDmg(rom.url)
        // DS games look like DSiWare forwarders by default; the others get the 3D model.
        bannerStyle = rom.system == .nds ? .dsTile : BannerTemplates.get(rom.system) != nil ? .model3D : .cartridge
        lookUpArt()
        if rom.system == .gba {
            let url = rom.url
            Task.detached {
                let detected = (try? Data(contentsOf: url)).map { GbaSaveType.detect(Array($0)) }
                await MainActor.run { self.detectedSave = detected }
            }
        }
        refreshPreviews()
    }

    var displayTitle: String { shortTitle.isEmpty ? rom.internalTitle : shortTitle }

    var uniqueId: UInt32? {
        let text = uniqueIdText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "0x", with: "")
        guard let value = UInt32(text, radix: 16),
              BuildJob.validUniqueIdRange(for: rom.system).contains(value) else { return nil }
        return value
    }

    var uniqueIdRangeText: String {
        let range = BuildJob.validUniqueIdRange(for: rom.system)
        return String(format: "0x%05X–0x%05X", range.lowerBound, range.upperBound)
    }

    var isBusy: Bool { status == .building || status == .uploading }

    /// Why this game cannot be built yet, if anything stops it.
    var blocker: String? {
        if uniqueId == nil { return "Unique ID moet hexadecimaal zijn, binnen \(uniqueIdRangeText)." }
        if shortTitle.trimmingCharacters(in: .whitespaces).isEmpty { return "Vul een titel in." }
        switch rom.system {
        case .gb where !GbVcTemplate.isInstalled():
            return "Importeer eerst een GB/GBC-donor in Instellingen."
        case .nds where !ndsSdPath.hasPrefix("sd:/"):
            return "Het SD-pad moet beginnen met sd:/."
        default:
            return nil
        }
    }

    func job(output: URL) -> BuildJob? {
        guard let uniqueId else { return nil }
        var job = BuildJob(rom: rom, output: output)
        job.titleLines = [shortTitle, longTitle.isEmpty ? shortTitle : longTitle, publisher]
        job.uniqueId = uniqueId
        job.iconImage = iconImage
        job.iconArt = resolvedIconArt
        job.bannerImage = resolvedBannerArt
        job.bannerStyle = bannerStyle
        job.bannerSound = bannerSound
        job.ipsPatch = ipsPatch
        job.gbaSaveType = gbaSave
        job.gbaScreen = gbaScreen
        job.gbaGhosting = UInt8(gbaGhosting.rounded())
        job.gbOptions = gbOptions
        job.ndsSdPath = ndsSdPath
        return job
    }

    func art(_ choice: ArtChoice) -> URL? {
        switch choice {
        case .boxArt: match?.boxArt
        case .titleScreen: match?.titleScreen
        case .snapshot: match?.snapshot
        case .none: nil
        }
    }

    /// The label or full banner image: the user's own, else the chosen download.
    var resolvedBannerArt: URL? { bannerImage ?? art(labelArt) }
    var resolvedIconArt: URL? { rom.system == .nds ? nil : art(iconArt) }

    /// Finds the game in the No-Intro database and downloads its pictures.
    func lookUpArt() {
        guard !lookingUp else { return }
        lookingUp = true
        let rom = rom
        Task {
            let found = await ArtDatabase.lookup(rom)
            match = found
            if let found {
                // Use the official name when the user has not edited the title yet.
                let official = found.name.map { RomInfo.displayName(URL(fileURLWithPath: $0 + ".x"), fallback: $0) } ?? ""
                // DS banners carry good titles of their own; keep them.
                if rom.system != .nds, shortTitle == rom.titleLines[0] && longTitle == rom.titleLines[1], !official.isEmpty {
                    shortTitle = official
                    longTitle = official
                }
                if found.boxArt == nil { labelArt = found.titleScreen != nil ? .titleScreen : .snapshot }
                if found.titleScreen == nil { iconArt = found.boxArt != nil ? .boxArt : .none }
            }
            lookingUp = false
            lookupDone = true
        }
    }

    private var romIcon: [UInt8]? {
        rom.system == .nds ? try? NdsRom.icon(rom.url) : nil
    }

    func refreshPreviews() {
        do {
            let icon = try Art.renderIcon(system: rom.system, title: displayTitle, custom: iconImage,
                                          romIcon: romIcon, art: resolvedIconArt)
            let banner: CGImage
            if bannerStyle == .model3D, let template = BannerTemplates.get(rom.system) {
                let art = try resolvedBannerArt.map(Art.loadImage) ?? (rom.system == .nds ? icon : nil)
                banner = try template.renderArtTexture(art: art, title: displayTitle)
                previewIsTexture = true
                let second = publisher.isEmpty ? nil : publisher
                preview3D = BannerTemplates.model(rom.system).flatMap { model in
                    guard let textures = try? template.previewTextures(art: art, title: displayTitle, year: second)
                    else { return nil }
                    var preview = BannerPreview(model: model, textures: textures)
                    // A cleared texture (YANBF) is mostly empty: frame just the art.
                    let region = template.config.art
                    if region.clearAll == true, let texture = template.cgfx.texture(named: region.texture) {
                        let w = Float(texture.width), h = Float(texture.height)
                        let used = art.map { Float(region.height) * Float($0.width) / Float($0.height) } ?? Float(region.width)
                        preview.focus = model.bounds(ofUV: (Float(region.x) / w, Float(region.y) / h,
                                                            min(Float(region.x) + used, w) / w,
                                                            Float(region.y + region.height) / h), texture: region.texture)
                    }
                    return preview
                }
            } else {
                banner = try Art.renderBanner(style: bannerStyle, system: rom.system, isColor: rom.isColor,
                                              title: displayTitle, art: resolvedBannerArt, icon: icon,
                                              textLines: BuildJob.bannerTextLines(
                                                rom: rom, titleLines: [shortTitle, longTitle, publisher]))
                previewIsTexture = false
                preview3D = nil
            }
            iconPreview = NSImage(cgImage: icon, size: NSSize(width: icon.width, height: icon.height))
            bannerPreview = NSImage(cgImage: banner, size: NSSize(width: banner.width, height: banner.height))
            previewError = nil
        } catch {
            previewError = error.localizedDescription
        }
    }
}

/// The queue, app-wide preferences and the build/upload flow.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var items: [GameItem] = []
    var selection: GameItem.ID?
    var showsLog = false
    var dropTargeted = false
    var alert: String?

    // Preferences
    var outputFolder: URL = AppModel.storedURL("outputFolder")
        ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] {
        didSet { UserDefaults.standard.set(outputFolder, forKey: "outputFolder") }
    }
    var ftpHost: String = UserDefaults.standard.string(forKey: "ftpHost") ?? "" {
        didSet { UserDefaults.standard.set(ftpHost, forKey: "ftpHost") }
    }
    var ftpPort: Int = UserDefaults.standard.object(forKey: "ftpPort") as? Int ?? 5000 {
        didSet { UserDefaults.standard.set(ftpPort, forKey: "ftpPort") }
    }
    var uploadCia: Bool = UserDefaults.standard.bool(forKey: "uploadCia") {
        didSet { UserDefaults.standard.set(uploadCia, forKey: "uploadCia") }
    }
    var uploadNdsRom: Bool = UserDefaults.standard.object(forKey: "uploadNdsRom") as? Bool ?? true {
        didSet { UserDefaults.standard.set(uploadNdsRom, forKey: "uploadNdsRom") }
    }
    var ciaFolderOnSd: String = UserDefaults.standard.string(forKey: "ciaFolderOnSd") ?? "/cias" {
        didSet { UserDefaults.standard.set(ciaFolderOnSd, forKey: "ciaFolderOnSd") }
    }

    var ftpConfigured: Bool { !ftpHost.trimmingCharacters(in: .whitespaces).isEmpty }
    var selected: GameItem? { items.first { $0.id == selection } }
    var isBuilding: Bool { items.contains { $0.isBusy } }
    var buildable: [GameItem] { items.filter { $0.blocker == nil && !$0.isBusy } }

    private static func storedURL(_ key: String) -> URL? { UserDefaults.standard.url(forKey: key) }

    func add(_ urls: [URL]) {
        var errors: [String] = []
        var last: GameItem?
        for url in urls {
            if let existing = items.first(where: { $0.rom.url == url }) {
                last = existing
                continue
            }
            do {
                let item = GameItem(rom: try RomInfo.read(url))
                items.append(item)
                last = item
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if let last { selection = last.id }
        if !errors.isEmpty { alert = errors.joined(separator: "\n") }
    }

    func remove(_ item: GameItem) {
        guard !item.isBusy else { return }
        items.removeAll { $0.id == item.id }
        if selection == item.id { selection = items.first?.id }
    }

    func outputURL(for item: GameItem) -> URL {
        outputFolder.appendingPathComponent(Builder.outputName(for: item.displayTitle))
    }

    func build(_ targets: [GameItem]) {
        let queue = targets.filter { $0.blocker == nil && !$0.isBusy }
        guard !queue.isEmpty else { return }
        for item in queue { item.status = .idle }
        Task {
            // One at a time: makerom and the FTP link do not gain from parallel runs.
            for item in queue { await build(item) }
        }
    }

    private func build(_ item: GameItem) async {
        guard let job = item.job(output: outputURL(for: item)) else { return }
        item.status = .building
        item.log = []
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
        do {
            let cia = try await Builder.build(job, log: log)
            if ftpConfigured && (uploadCia || (item.rom.system == .nds && uploadNdsRom)) {
                item.status = .uploading
                let target = FtpUpload.Target(host: ftpHost, port: ftpPort)
                if uploadCia {
                    let folder = ciaFolderOnSd.hasSuffix("/") ? ciaFolderOnSd : ciaFolderOnSd + "/"
                    try await FtpUpload.upload(cia, to: folder + cia.lastPathComponent, target: target, log: log)
                }
                if item.rom.system == .nds && uploadNdsRom {
                    try await FtpUpload.upload(item.rom.url, to: FtpUpload.remotePath(forSdPath: job.ndsSdPath),
                                               target: target, log: log)
                }
            }
            item.status = .done(cia)
        } catch {
            item.log.append("Fout: \(error.localizedDescription)")
            item.status = .failed(error.localizedDescription)
        }
    }

    /// Converts the item's emulator save and puts it on the 3DS (FTP) or in a chosen folder.
    func transferSave(_ item: GameItem, upload: Bool) {
        guard let saveURL = item.emulatorSave, let uniqueId = item.uniqueId else { return }
        var exportFolder: URL?
        if !upload {
            let panel = NSOpenPanel()
            panel.message = "Kies de root van je SD-kaart, of een map om de bestanden in te zetten"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            exportFolder = url
        }
        item.savingBusy = true
        item.saveResult = nil
        let target = FtpUpload.Target(host: ftpHost, port: ftpPort)
        Task {
            do {
                let save = try Array(Data(contentsOf: saveURL))
                let plan: SaveTransfer.Plan
                switch item.rom.system {
                case .nds:
                    plan = try SaveTransfer.nds(save: save, romSdPath: item.ndsSdPath)
                case .gba:
                    let type = try item.gbaSave ?? item.detectedSave ?? GbaSaveType.detect(Array(Data(contentsOf: item.rom.url)))
                    plan = try SaveTransfer.gba(save: save, saveType: type, uniqueId: uniqueId, shortTitle: item.shortTitle)
                case .gb:
                    let rom = Array(try Data(contentsOf: item.rom.url))
                    plan = try SaveTransfer.gb(save: save, rom: rom, uniqueId: uniqueId, shortTitle: item.shortTitle)
                }
                let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
                if let exportFolder {
                    try SaveTransfer.export(plan, to: exportFolder)
                } else {
                    try await SaveTransfer.upload(plan, target: target, log: log)
                }
                let where_ = exportFolder.map { "naar \($0.lastPathComponent)" } ?? "naar je 3DS"
                item.saveResult = SaveResult(ok: true, message: "Save gekopieerd \(where_): "
                    + plan.files.map(\.sdPath).joined(separator: ", "), notes: plan.notes, steps: plan.steps)
            } catch {
                item.saveResult = SaveResult(ok: false, message: error.localizedDescription)
            }
            item.savingBusy = false
        }
    }

    func openRoms() {
        let panel = NSOpenPanel()
        panel.message = "Kies een of meer ROMs"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["gb", "gbc", "gba", "nds"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let url = panel.url { outputFolder = url }
    }
}

/// Opens a file panel for the given extensions.
@MainActor
func chooseFile(_ extensions: [String], message: String) -> URL? {
    let panel = NSOpenPanel()
    panel.message = message
    panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
    panel.allowsOtherFileTypes = true
    return panel.runModal() == .OK ? panel.url : nil
}

/// File URLs from a drop.
func loadURLs(_ providers: [NSItemProvider], _ handler: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let collected = URLBox()
    for provider in providers {
        group.enter()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url { collected.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) { MainActor.assumeIsolated { handler(collected.urls) } }
}

private final class URLBox: @unchecked Sendable {
    private var storage: [URL] = []
    private let lock = NSLock()
    func append(_ url: URL) { lock.lock(); storage.append(url); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return storage }
}
