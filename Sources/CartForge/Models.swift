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
        case .titleScreen: String(localized: "Titelscherm")
        case .snapshot: "In-game"
        case .none: String(localized: "Geen")
        }
    }
}

/// The border a GB/GBC game shows with SELECT or START.
enum BorderStyle: String, CaseIterable, Identifiable {
    case original, drawn, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .original: String(localized: "Van de donor")
        case .drawn: String(localized: "Eigen ontwerp")
        case .custom: String(localized: "Eigen bestand")
        }
    }
}

struct SaveResult {
    var ok: Bool
    var message: String
    var notes: [String] = []
    var steps: [SaveTransfer.Step] = []
    var fallback: [SaveTransfer.Step] = []
    var files: [String] = []
}

/// 3D banner models per system, read once; Settings resets it after an import.
@MainActor
enum BannerTemplates {
    private static var cache: [GameSystem: BannerTemplate?] = [:]
    private static var models: [GameSystem: CgfxModel?] = [:]
    private static var face: [UInt8]??
    private static var bodies: [GameSystem: ColorRGB?] = [:]

    /// The donor's shell colour when its 3D model can be recoloured.
    static func donorBody(_ system: GameSystem) -> ColorRGB? {
        if let cached = bodies[system] { return cached }
        let color = get(system)?.donorBodyColor
        bodies[system] = color
        return color
    }

    /// The GB/GBC donor's border file, read once.
    static var donorFace: [UInt8]? {
        if let face { return face }
        let loaded = GbVcTemplate.donorFace()
        face = .some(loaded)
        return loaded
    }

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
        face = nil
        bodies = [:]
    }
}

/// One ROM in the queue with everything the user can set for it.
@MainActor
@Observable
final class GameItem: Identifiable {
    enum Status: Equatable {
        case idle, building, uploading, done(URL), failed(String)
        /// In the build queue, waiting for the games before it.
        case queued
        /// Stopped by the user.
        case cancelled
    }

    let id = UUID()
    let rom: RomInfo
    var shortTitle: String { didSet { schedulePreviews() } }
    var longTitle: String { didSet { schedulePreviews() } }
    var publisher: String { didSet { schedulePreviews() } }
    private var previewTask: Task<Void, Never>?
    private let restoring: Bool
    /// While saved values are filled in, each change would redraw all previews; once is enough.
    @ObservationIgnored private var holdsPreviews: Bool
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
    var dsSettings = DsGameSettings()
    // Look
    var bannerStyle: BannerStyle = .cartridge { didSet { refreshPreviews() } }
    /// For the 3D style the preview is the model's texture, not a 256x128 banner.
    var previewIsTexture = false
    /// The model with this game's art, for the rotating 3D preview.
    var preview3D: BannerPreview?
    var labelArt: ArtChoice = .boxArt { didSet { refreshPreviews() } }
    /// GB/GBC: the shell colour of the 3D banner's console; nil keeps the donor's.
    var bodyColor: ColorRGB? { didSet { if bodyColor != oldValue { refreshPreviews() } } }
    /// GB/GBC: which border the game shows with SELECT or START.
    var borderStyle: BorderStyle = .original { didSet { refreshPreviews() } }
    var borderImage: URL? { didSet { refreshPreviews() } }
    /// The top screen with the border, as the 3DS shows it.
    var borderPreview: NSImage?
    var borderProblem: String?
    /// For GB/GBA: which downloaded picture becomes the icon. DS games use their own icon.
    var iconArt: ArtChoice = .titleScreen { didSet { refreshPreviews() } }
    var match: ArtDatabase.Match? {
        didSet {
            refreshPreviews()
            heroCover = (match?.cover ?? match?.boxArt).flatMap { NSImage(contentsOf: $0) }
        }
    }
    /// The game's cover in the best quality found, for the header of the project.
    var heroCover: NSImage?
    enum RomUpload: Equatable { case idle, busy, done(String), failed(String) }
    var romUpload: RomUpload = .idle
    /// The running build, upload or install of this game, so Stop can cancel it.
    var work: Task<Void, Never>?
    /// The running copy of the .nds to the SD card.
    var romWork: Task<Void, Never>?
    // Save import
    var emulatorSave: URL?
    var saveResult: SaveResult?
    /// Which route the save steps show: 0 Checkpoint, 1 GodMode9.
    var saveRoute = 0
    var savingBusy = false
    var lookingUp = false
    var lookupDone = false

    var status: Status = .idle
    /// Upload or copy progress (0...1) while a file goes to the 3DS, else nil.
    var transferProgress: Double?
    var log: [String] = []
    var iconPreview: NSImage?
    var bannerPreview: NSImage?
    var previewError: String?

    /// `restoring`: the saved values follow, so the title is not replaced by the database name.
    /// `avoiding`: unique IDs of the other projects, so two new games never get the same one.
    init(rom: RomInfo, restoring: Bool = false, avoiding takenIds: Set<UInt32> = []) {
        self.rom = rom
        self.restoring = restoring
        holdsPreviews = restoring
        shortTitle = rom.titleLines[0]
        longTitle = rom.titleLines[1]
        publisher = rom.titleLines[2]
        // A restored game gets its saved ID right after; skip reading the whole ROM for a checksum.
        uniqueIdText = restoring ? "" : String(format: "%05X", IdRegistry.suggestedId(for: rom, avoiding: takenIds))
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

    /// The saved values are in place: draw the previews, after the window is up.
    func finishRestoring() {
        holdsPreviews = false
        schedulePreviews()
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

    /// Building, or a ROM or save on its way to or from the 3DS: the project must stay in the list.
    var isTransferring: Bool { isBusy || romUpload == .busy || savingBusy }

    var canBuild: Bool { blocker == nil && !isBusy && status != .queued }

    /// Another built game that already uses this unique ID (installing would replace it).
    var idClash: String? { uniqueId.flatMap { IdRegistry.otherGame(using: $0, besides: rom) } }

    /// Another project in the list with the same unique ID: on the 3DS one would replace the other.
    var listClash: GameItem? {
        guard let id = uniqueId else { return nil }
        return AppModel.shared.items.first { $0 !== self && $0.uniqueId == id }
    }

    /// A file the user chose that is not there now, e.g. a patch on a disk that is not connected.
    /// Building without it would quietly give another game.
    private var missingFile: URL? {
        var files = [iconImage, bannerImage, bannerSound]
        if rom.system != .nds { files.append(ipsPatch) }
        if rom.system == .gb, borderStyle == .custom { files.append(borderImage) }
        return files.compactMap { $0 }.first { !FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Why this game cannot be built yet, if anything stops it.
    var blocker: String? {
        if uniqueId == nil { return String(localized: "Unique ID moet hexadecimaal zijn, binnen \(uniqueIdRangeText).") }
        if shortTitle.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Vul een titel in.") }
        if let other = listClash {
            return String(localized: "\(other.displayTitle) in de lijst heeft dezelfde unique ID. Geef een van beide een andere.")
        }
        if let missingFile {
            return String(localized: "\(missingFile.lastPathComponent) is niet te vinden. Sluit de schijf aan waar het bestand op staat, of kies het opnieuw.")
        }
        switch rom.system {
        case .gb where !GbVcTemplate.isInstalled():
            return String(localized: "Importeer eerst een GB/GBC-donor in Instellingen.")
        case .nds where BuildJob.ndsSdPathProblem(ndsSdPath) != nil:
            return BuildJob.ndsSdPathProblem(ndsSdPath)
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
        if rom.system == .gb {
            job.bodyColor = bodyColor
            job.border = borderChoice ?? .original
        }
        return job
    }

    /// The shell colour the drawn border uses: the chosen one, else the donor's.
    var effectiveBodyColor: ColorRGB {
        bodyColor ?? BannerTemplates.donorBody(rom.system) ?? ShellColors.gbc[1].color
    }

    /// The border for a build; nil when a custom border is chosen but no file is set.
    var borderChoice: BorderChoice? {
        switch borderStyle {
        case .original: .original
        case .drawn: .drawn(effectiveBodyColor)
        case .custom: borderImage.map(BorderChoice.custom)
        }
    }

    private func refreshBorder(game: CGImage?) {
        borderProblem = nil
        guard rom.system == .gb, let donor = BannerTemplates.donorFace else {
            borderPreview = nil
            return
        }
        do {
            let picture: [UInt8]
            if borderStyle == .custom, let borderImage {
                let custom = try Border.custom(borderImage)
                picture = custom.rgba
                if custom.coveredWindow {
                    borderProblem = String(localized: "Het gamevenster in deze rand was niet doorzichtig; CartForge heeft het uitgeknipt.")
                }
            } else {
                picture = try Border.picture(borderChoice ?? .original, donor: donor)
            }
            let screen = try Border.screen(picture, game: game)
            borderPreview = NSImage(cgImage: screen, size: NSSize(width: screen.width, height: screen.height))
        } catch {
            borderPreview = nil
            borderProblem = error.localizedDescription
        }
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
        guard AppModel.shared.lookUpOnline else {
            lookupDone = true
            return
        }
        lookingUp = true
        let rom = rom
        Task {
            let found = await ArtDatabase.lookup(rom)
            match = found
            if let found {
                // Use the official name when the user has not edited the title yet.
                // DS banners carry good titles of their own; keep them.
                if rom.system != .nds, !restoring, let name = found.name,
                   shortTitle == rom.titleLines[0] && longTitle == rom.titleLines[1] {
                    let titles = Titles.fromNoIntro(name)
                    shortTitle = titles.short
                    longTitle = titles.long
                }
                // Only replace a choice whose picture does not exist, so a restored choice stays.
                if !Self.has(labelArt, in: found) { labelArt = found.boxArt != nil ? .boxArt : found.titleScreen != nil ? .titleScreen : .snapshot }
                if !Self.has(iconArt, in: found) { iconArt = found.titleScreen != nil ? .titleScreen : found.boxArt != nil ? .boxArt : .none }
            }
            lookingUp = false
            lookupDone = true
        }
    }

    private static func has(_ choice: ArtChoice, in match: ArtDatabase.Match) -> Bool {
        switch choice {
        case .boxArt: match.boxArt != nil
        case .titleScreen: match.titleScreen != nil
        case .snapshot: match.snapshot != nil
        case .none: true
        }
    }

    private var romIcon: [UInt8]? {
        rom.system == .nds ? try? NdsRom.icon(rom.url) : nil
    }

    /// Redraws the previews a moment after typing stops.
    func schedulePreviews() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refreshPreviews()
        }
    }

    func refreshPreviews() {
        guard !holdsPreviews else { return }
        do {
            let icon = try Art.renderIcon(system: rom.system, title: displayTitle, custom: iconImage,
                                          romIcon: romIcon, art: resolvedIconArt)
            let banner: CGImage
            if bannerStyle == .model3D, let template = BannerTemplates.get(rom.system) {
                let art = try resolvedBannerArt.map(Art.loadImage) ?? (rom.system == .nds ? icon : nil)
                let body = rom.system == .gb ? bodyColor : nil
                banner = try template.renderArtTexture(art: art, title: displayTitle, body: body)
                previewIsTexture = true
                let second = publisher.isEmpty ? nil : publisher
                preview3D = BannerTemplates.model(rom.system).flatMap { model in
                    guard let textures = try? template.previewTextures(art: art, title: displayTitle, year: second, body: body)
                    else { return nil }
                    var preview = BannerPreview(model: model, textures: textures, modelKey: rom.system.rawValue)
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
            refreshBorder(game: match?.titleScreen.flatMap { try? Art.loadImage($0) })
        } catch {
            previewError = error.localizedDescription
        }
    }
}

enum AfterBuild: String, CaseIterable, Identifiable {
    case nothing, ftp, fbi, qr, sdCard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .nothing: String(localized: "Niets")
        case .ftp: String(localized: "Uploaden via ftpd")
        case .fbi: String(localized: "Installeren via FBI (netwerk)")
        case .qr: String(localized: "Installeren via FBI (QR-code)")
        case .sdCard: String(localized: "Kopiëren naar SD-kaart")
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
    /// The QR install sheet: the game and its serving session.
    var qrInstall: (title: String, state: QrInstall)?
    /// What the next QR sheet shows, once the open one is closed.
    private var nextQr: (files: [URL], title: String)?

    // Preferences
    var outputFolder: URL = AppModel.storedURL("outputFolder")
        ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] {
        didSet { UserDefaults.standard.set(outputFolder, forKey: "outputFolder") }
    }
    /// The sidebar shows the queue in a section per console.
    var groupBySystem: Bool = UserDefaults.standard.object(forKey: "groupBySystem") as? Bool ?? true {
        didSet { UserDefaults.standard.set(groupBySystem, forKey: "groupBySystem") }
    }
    /// Consoles whose section is folded in the sidebar.
    var collapsedSystems: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "collapsedSystems") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsedSystems), forKey: "collapsedSystems") }
    }

    /// Per system (GameSystem raw value): the settings new games start with.
    var systemDefaults: [String: SystemDefaults] = SystemDefaults.load() {
        didSet { SystemDefaults.save(systemDefaults) }
    }
    /// The DS Game Forwarder pack was put on the card, or a check found it there.
    var dsPackOnCard: Bool = UserDefaults.standard.bool(forKey: "dsPackOnCard") {
        didSet { UserDefaults.standard.set(dsPackOnCard, forKey: "dsPackOnCard") }
    }
    /// bootstrap.cia is a DSi title in the 3DS's internal memory, which the app cannot see: the user
    /// says it is installed.
    var bootstrapInstalled: Bool = UserDefaults.standard.bool(forKey: "bootstrapInstalled") {
        didSet { UserDefaults.standard.set(bootstrapInstalled, forKey: "bootstrapInstalled") }
    }
    /// The last check of the setup on the 3DS, and what it found for the forwarder pack.
    var setupCheckedAt: Date?
    var dsPackCheck: SetupState?
    var checkingSetup = false

    /// DS forwarders only start a game once both are on the 3DS.
    var dsReady: Bool { dsPackOnCard && bootstrapInstalled }

    /// Looks on the SD card (ftpd or a mounted card) for the forwarder pack.
    func checkSetup() {
        guard let access = sdAccess, !checkingSetup else {
            dsPackCheck = .unknown
            return
        }
        checkingSetup = true
        Task {
            let state = await SetupCheck.forwarderPack(on: access)
            dsPackCheck = state
            if state == .done { dsPackOnCard = true }
            if state == .needed { dsPackOnCard = false }
            setupCheckedAt = Date()
            checkingSetup = false
        }
    }

    /// Which part of the project page is shown; kept when switching projects.
    var detailTab: DetailTab = .general

    /// Art and official names from libretro and GameTDB; off means nothing about the games leaves the Mac.
    var lookUpOnline: Bool = UserDefaults.standard.object(forKey: "lookUpOnline") as? Bool ?? true {
        didSet { UserDefaults.standard.set(lookUpOnline, forKey: "lookUpOnline") }
    }
    var ftpHost: String = UserDefaults.standard.string(forKey: "ftpHost") ?? "" {
        didSet { UserDefaults.standard.set(ftpHost, forKey: "ftpHost") }
    }
    var ftpPort: Int = UserDefaults.standard.object(forKey: "ftpPort") as? Int ?? 5000 {
        didSet { UserDefaults.standard.set(ftpPort, forKey: "ftpPort") }
    }
    /// What happens with a CIA once it is built.
    var afterBuild: AfterBuild = UserDefaults.standard.string(forKey: "afterBuild").flatMap(AfterBuild.init)
        ?? (UserDefaults.standard.bool(forKey: "uploadCia") ? .ftp : .nothing) {
        didSet { UserDefaults.standard.set(afterBuild.rawValue, forKey: "afterBuild") }
    }
    /// Root of the 3DS SD card when it is mounted (card reader).
    var sdCardRoot: URL? = UserDefaults.standard.url(forKey: "sdCardRoot") ?? SdCardAccess.detect().first {
        didSet { UserDefaults.standard.set(sdCardRoot, forKey: "sdCardRoot") }
    }
    var uploadNdsRom: Bool = UserDefaults.standard.object(forKey: "uploadNdsRom") as? Bool ?? true {
        didSet { UserDefaults.standard.set(uploadNdsRom, forKey: "uploadNdsRom") }
    }
    var ciaFolderOnSd: String = UserDefaults.standard.string(forKey: "ciaFolderOnSd") ?? "/cias" {
        didSet { UserDefaults.standard.set(ciaFolderOnSd, forKey: "ciaFolderOnSd") }
    }

    var ftpConfigured: Bool { !ftpHost.trimmingCharacters(in: .whitespaces).isEmpty }
    var sdCardMounted: Bool { sdCardRoot.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// Where saves and files go: the mounted SD card if there is one, else ftpd.
    var sdAccess: SdAccess? {
        if afterBuild == .sdCard || !ftpConfigured, sdCardMounted, let root = sdCardRoot { return SdCardAccess(root: root) }
        if ftpConfigured { return FtpAccess(target: FtpUpload.Target(host: ftpHost, port: ftpPort)) }
        if sdCardMounted, let root = sdCardRoot { return SdCardAccess(root: root) }
        return nil
    }

    /// A short description of `afterBuild` for the detail view, or nil when it does nothing.
    var afterBuildSummary: String? {
        switch afterBuild {
        case .nothing: nil
        // When the chosen route cannot work, say so here instead of only failing after the build.
        case .ftp: ftpConfigured ? String(localized: "Na het bouwen naar \(ftpHost) uploaden (ftpd)")
            : String(localized: "Vul het IP-adres van je 3DS in om na het bouwen te uploaden")
        case .fbi: ftpConfigured ? String(localized: "Na het bouwen installeren via FBI op \(ftpHost)")
            : String(localized: "Vul het IP-adres van je 3DS in om na het bouwen via FBI te installeren")
        case .qr: String(localized: "Na het bouwen een QR-code tonen voor FBI")
        case .sdCard: sdCardMounted ? String(localized: "Na het bouwen naar de SD-kaart \(sdCardRoot!.lastPathComponent) kopiëren")
            : String(localized: "SD-kaart niet gevonden: na het bouwen wordt niets gekopieerd")
        }
    }
    var selected: GameItem? { items.first { $0.id == selection } }
    var isBuilding: Bool { buildQueue != nil || items.contains { $0.isBusy } }
    /// "Back-up van alle saves" is fetching saves from the 3DS.
    var backingUpSaves = false
    /// Work that must not be cut off by quitting or by restarting for an update: building and
    /// sending, saves, the QR install's file server, ROMs being read, and the DS setup in Settings.
    var isBusy: Bool {
        buildQueue != nil || items.contains(where: \.isTransferring) || backingUpSaves || qrInstall != nil
            || nextQr != nil || addingRemaining > 0
            || SettingsModel.shared.busy || SettingsModel.shared.packBusy
    }
    var buildable: [GameItem] { items.filter(\.canBuild) }

    private static func storedURL(_ key: String) -> URL? { UserDefaults.standard.url(forKey: key) }

    /// ROMs still to be added (shown with a Stop button while the app reads them).
    var addingRemaining = 0
    private var addTask: Task<Void, Never>?

    /// Adds ROMs; folders are searched (also subfolders). The same game is added only once, also
    /// under another file name (same contents). Reading the files (a checksum of every ROM) runs off
    /// the main actor and one ROM at a time, so the window stays responsive and order and duplicate
    /// checks are the same as before; each batch waits for the one before it.
    func add(_ urls: [URL]) {
        let previous = addTask
        addTask = Task {
            // A stop reaches the batches before this one too.
            await withTaskCancellationHandler { await previous?.value } onCancel: { previous?.cancel() }
            guard !Task.isCancelled else { return }
            await addBatch(urls)
        }
    }

    /// Stops adding, also batches that still wait: what is already in the list stays.
    func stopAdding() {
        addTask?.cancel()
    }

    private func addBatch(_ urls: [URL]) async {
        let files = await Task.detached(priority: .userInitiated) { RomIntake.romFiles(in: urls) }.value
        guard !files.isEmpty, !Task.isCancelled else { return }
        addingRemaining += files.count
        var left = files.count
        defer { addingRemaining -= left }  // what a stop left unread
        let selectionAtStart = selection
        var errors: [String] = []
        var duplicates: [String] = []
        var last: GameItem?
        var firstNew: GameItem?
        let existing = items.map(\.rom)
        var keys = await Task.detached(priority: .userInitiated) { Set(existing.map { IdRegistry.key(for: $0) }) }.value
        for url in files {
            if Task.isCancelled { break }
            defer { addingRemaining -= 1; left -= 1 }
            if let existing = items.first(where: { $0.rom.url == url }) {
                last = existing
                continue
            }
            do {
                let prepared = try await Task.detached(priority: .userInitiated) { try RomIntake.prepare(url) }.value
                guard !keys.contains(prepared.key) else {
                    duplicates.append(url.lastPathComponent)
                    continue
                }
                keys.insert(prepared.key)
                let item: GameItem
                if let saved = QueueStore.takeUnresolved(prepared.info) {
                    item = saved  // its ROM was missing at launch: the project comes back as it was
                } else {
                    item = GameItem(rom: prepared.info, avoiding: Set(items.compactMap(\.uniqueId)))
                    if let defaults = systemDefaults[prepared.info.system.rawValue] { item.applyDefaults(defaults) }
                }
                items.append(item)
                last = item
                if firstNew == nil { firstNew = item }
                // Show the first new game right away, unless the user picked another one meanwhile.
                if item === firstNew, selection == selectionAtStart { selection = item.id }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if let last, selection == selectionAtStart || selection == firstNew?.id { selection = last.id }
        var messages = errors
        if !duplicates.isEmpty {
            messages.append(String(localized: "Al in de lijst (zelfde game): ") + duplicates.joined(separator: ", "))
        }
        if !messages.isEmpty, !Task.isCancelled { alert = messages.joined(separator: "\n") }
        QueueStore.save(self)
    }

    func remove(_ item: GameItem) {
        guard !item.isTransferring else { return }
        waiting.removeAll { $0 === item }
        items.removeAll { $0.id == item.id }
        if selection == item.id { selection = items.first?.id }
        QueueStore.save(self)
    }

    /// Where this game's CIA goes. Another project with the same title, or a file under that name that
    /// is not this game's CIA, gives the name the unique ID, so nothing of another game is replaced.
    func outputURL(for item: GameItem) -> URL {
        let plain = Builder.outputName(for: item.displayTitle)
        let shared = items.contains { $0 !== item && Builder.outputName(for: $0.displayTitle) == plain }
        let url = ciaURL(for: item, withId: shared)
        guard !shared, FileManager.default.fileExists(atPath: url.path), Self.ciaId(url) != item.uniqueId else { return url }
        return ciaURL(for: item, withId: true)
    }

    private func ciaURL(for item: GameItem, withId: Bool) -> URL {
        outputFolder.appendingPathComponent(
            Builder.outputName(for: item.displayTitle, uniqueId: item.uniqueId, sharedWithOthers: withId))
    }

    /// Unique IDs read from CIA files, kept until the file changes: the views ask for them often.
    private static var ciaIds: [String: (date: Date?, size: Int?, id: UInt32?)] = [:]

    private static func ciaId(_ url: URL) -> UInt32? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date = attributes?[.modificationDate] as? Date, size = attributes?[.size] as? Int
        if let known = ciaIds[url.path], known.date == date, known.size == size { return known.id }
        let id = CiaVerifier.uniqueId(of: url)
        ciaIds[url.path] = (date, size, id)
        return id
    }

    /// Games waiting for their turn in the build queue.
    private var waiting: [GameItem] = []

    /// Puts games in the build queue. There is one queue: games added while it runs are built after it.
    func build(_ targets: [GameItem]) {
        let new = targets.filter(\.canBuild)
        // Building several games: say which ones were left out and why, instead of skipping them silently.
        let skipped = targets.compactMap { item in item.blocker.map { "\(item.displayTitle): \($0)" } }
        if targets.count > 1, !skipped.isEmpty {
            alert = String(localized: "Deze games worden niet gebouwd:") + "\n\n" + skipped.joined(separator: "\n")
        }
        guard !new.isEmpty else { return }
        for item in new { item.status = .queued }
        waiting += new
        startQueue()
    }

    private func startQueue() {
        guard buildQueue == nil, !waiting.isEmpty else { return }
        buildQueue = Task {
            await runQueue()
            buildQueue = nil
            startQueue()  // games added while a stopped queue was ending
        }
    }

    /// One at a time: makerom and the FTP link do not gain from parallel runs. Each game runs in its
    /// own task, so Stop on one game goes on with the next; Stop All cancels the queue.
    private func runQueue() async {
        let activity = Self.keepAwake(String(localized: "CIA's bouwen en versturen"))
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var built: [(title: String, cia: URL)] = []
        while !Task.isCancelled, let item = waiting.first {
            // "ROM op SD" may be copying this game's .nds: two copies to the same file would damage it.
            if let copy = item.romWork {
                await copy.value
                continue
            }
            waiting.removeFirst()
            // The project may have changed while it waited.
            if let problem = item.blocker {
                item.log.append(String(localized: "Fout: \(problem)"))
                item.status = .failed(problem)
                continue
            }
            item.status = .building
            let work = Task { await build(item) }
            item.work = work
            await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            item.work = nil
            if case .done(let cia) = item.status {
                built.removeAll { $0.cia == cia }
                built.append((item.displayTitle, cia))
            }
        }
        QueueStore.save(self)
        // QR route: one code for everything that was built.
        if afterBuild == .qr, let first = built.first {
            showQr(built.map(\.cia), title: built.count == 1 ? first.title : String(localized: "\(built.count) games"))
        }
    }

    private func build(_ item: GameItem) async {
        guard let job = item.job(output: outputURL(for: item)) else {
            item.status = .idle
            return
        }
        item.status = .building
        item.log = []
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
        let progress: @Sendable (Double) -> Void = { value in Task { @MainActor in item.transferProgress = value } }
        do {
            let cia = try await Builder.build(job, log: log)
            item.status = .uploading
            switch afterBuild {
            case .nothing:
                break
            case .qr:
                // The QR code appears once the whole queue is built; the .nds still has to reach the SD card.
                if item.rom.system == .nds && uploadNdsRom {
                    if sdCardMounted, let root = sdCardRoot {
                        try await putNds(item, at: job.ndsSdPath, to: SdCardAccess(root: root), log: log)
                    } else {
                        log(String(localized: "Let op: zet de .nds zelf op \(job.ndsSdPath) (via ftpd of de SD-kaart); FBI installeert alleen de CIA."))
                    }
                }
            case .ftp, .sdCard:
                guard let access: SdAccess = afterBuild == .sdCard
                    ? (sdCardMounted ? sdCardRoot.map { SdCardAccess(root: $0) } : nil)
                    : (ftpConfigured ? FtpAccess(target: FtpUpload.Target(host: ftpHost, port: ftpPort)) : nil)
                else {
                    // Not a green "done": the game is not on the 3DS.
                    throw afterBuild == .sdCard
                        ? InjectorError("De CIA is gebouwd, maar de SD-kaart is niet gevonden: er is niets gekopieerd. Sluit de kaart aan en bouw opnieuw.")
                        : InjectorError("De CIA is gebouwd, maar er is geen 3DS-adres ingesteld: er is niets verstuurd. Vul het IP-adres in bij Instellingen → 3DS-verbinding.")
                }
                let folder = ciaFolderOnSd.hasSuffix("/") ? ciaFolderOnSd : ciaFolderOnSd + "/"
                try await access.put(cia, at: folder + cia.lastPathComponent, log: log, progress: progress)
                if item.rom.system == .nds && uploadNdsRom {
                    try await putNds(item, at: job.ndsSdPath, to: access, log: log, progress: progress)
                }
                item.transferProgress = nil
            case .fbi:
                if item.rom.system == .nds && uploadNdsRom {
                    if sdCardMounted, let root = sdCardRoot {
                        try await putNds(item, at: job.ndsSdPath, to: SdCardAccess(root: root), log: log)
                    } else {
                        log(String(localized: "Let op: zet de .nds zelf op \(job.ndsSdPath) (via ftpd of de SD-kaart); FBI installeert alleen de CIA."))
                    }
                }
                try await FbiInstall.install([cia], host: ftpHost, log: log, progress: progress)
            }
            item.status = .done(cia)
        } catch {
            if Task.isCancelled || error is CancellationError {
                item.log.append(error is CancellationError ? String(localized: "Gestopt. De vorige CIA is niet veranderd.")
                                                           : String(localized: "Gestopt: \(error.localizedDescription)"))
                item.status = .cancelled
            } else {
                item.log.append(String(localized: "Fout: \(error.localizedDescription)"))
                item.status = .failed(error.localizedDescription)
            }
        }
        item.transferProgress = nil
    }

    /// The running build queue (Build, Build All).
    private var buildQueue: Task<Void, Never>?

    /// Stops this game's build, upload or install, and its ROM copy; a waiting game leaves the queue.
    func stop(_ item: GameItem) {
        if item.status == .queued {
            waiting.removeAll { $0 === item }
            item.status = .cancelled
        }
        item.work?.cancel()
        item.romWork?.cancel()
    }

    /// Stops the build queue and everything running for any game.
    func stopAll() {
        for item in waiting { item.status = .idle }
        waiting = []
        buildQueue?.cancel()
        for item in items { stop(item) }
    }

    /// Keeps the Mac from sleeping while files go to the 3DS.
    static func keepAwake(_ reason: String) -> NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: reason)
    }

    /// The item's CIA on disk: from the last build, also when the install step after it failed. A CIA
    /// with this title but another unique ID is another game's.
    func builtCia(_ item: GameItem) -> URL? {
        if case .done(let url) = item.status { return url }
        guard let id = item.uniqueId else { return nil }
        return [ciaURL(for: item, withId: true), ciaURL(for: item, withId: false)].first { Self.ciaId($0) == id }
    }

    /// Shows a QR code for FBI's "Scan QR Code" while the Mac serves the CIA.
    func installViaQr(_ item: GameItem) {
        guard let cia = builtCia(item) else { return }
        showQr([cia], title: item.displayTitle)
    }

    /// Shows the QR sheet. While one is open the 3DS may still be downloading from it, so the next one
    /// waits until it is closed.
    func showQr(_ files: [URL], title: String) {
        guard qrInstall == nil else {
            let all = (nextQr?.files ?? []).filter { !files.contains($0) } + files
            nextQr = (all, all.count == files.count ? title : String(localized: "\(all.count) games"))
            return
        }
        let state = QrInstall()
        state.start(files: files, host: ftpHost)
        qrInstall = (title, state)
    }

    func closeQrInstall() {
        guard let open = qrInstall else { return }
        open.state.stop()
        qrInstall = nil
        guard nextQr != nil else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(500))  // the closing sheet has to be gone first
            guard qrInstall == nil, let next = nextQr else { return }
            nextQr = nil
            showQr(next.files, title: next.title)
        }
    }

    /// Unique IDs of the titles installed on the 3DS (from the SD card), when checked.
    var installedIds: Set<UInt32>?
    var checkingInstalled = false

    /// Whether this game was built with its current ID before, so a title with that ID is this game.
    func knownBuilt(_ item: GameItem) -> Bool {
        item.uniqueId.map { IdRegistry.isRecorded(item.rom, id: $0) } ?? false
    }

    /// Reads which titles are installed on the 3DS (ftpd or SD card).
    func refreshInstalled() {
        guard let access = sdAccess, !checkingInstalled else { return }
        checkingInstalled = true
        Task {
            do {
                installedIds = try await InstalledTitles.uniqueIds(on: access)
            } catch {
                alert = error.localizedDescription
            }
            checkingInstalled = false
        }
    }

    /// Puts a DS game's .nds on the SD card, with its nds-bootstrap settings.
    private func putNds(_ item: GameItem, at sdPath: String, to access: SdAccess, log: @escaping @Sendable (String) -> Void,
                        progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let settings = item.dsSettings
        try await access.put(item.rom.url, at: FtpUpload.remotePath(forSdPath: sdPath), log: log, progress: progress)
        try await settings.put(forRom: sdPath, to: access, log: log)
    }

    /// Puts a DS game's .nds at its SD path (ftpd or the mounted card).
    func putNdsRom(_ item: GameItem) {
        // A build may be copying the same file.
        guard !item.isTransferring else { return }
        if let problem = BuildJob.ndsSdPathProblem(item.ndsSdPath) {
            alert = problem
            return
        }
        guard let access = sdAccess else {
            alert = String(localized: "Start ftpd op je 3DS en vul het IP-adres in, of koppel de SD-kaart (Instellingen → 3DS-verbinding).")
            return
        }
        item.romUpload = .busy
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
        item.romWork = Task {
            let activity = Self.keepAwake(String(localized: "ROM naar de SD-kaart"))
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let progress: @Sendable (Double) -> Void = { value in Task { @MainActor in item.transferProgress = value } }
                try await putNds(item, at: item.ndsSdPath, to: access, log: log, progress: progress)
                item.romUpload = .done(access.label)
            } catch {
                item.romUpload = Task.isCancelled ? .idle : .failed(error.localizedDescription)
                if Task.isCancelled { item.log.append(String(localized: "Kopiëren gestopt: \(error.localizedDescription)")) }
            }
            item.transferProgress = nil
            item.romWork = nil
        }
    }

    /// Installs a built CIA with FBI's remote install.
    func installViaFbi(_ item: GameItem) {
        guard !item.isTransferring, item.status != .queued, let cia = builtCia(item) else { return }
        item.status = .uploading
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
        let progress: @Sendable (Double) -> Void = { value in Task { @MainActor in item.transferProgress = value } }
        item.work = Task {
            let activity = Self.keepAwake(String(localized: "Installeren via FBI"))
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await FbiInstall.install([cia], host: ftpHost, log: log, progress: progress)
                item.status = .done(cia)
            } catch {
                item.log.append(String(localized: "Fout: \(error.localizedDescription)"))
                if !Task.isCancelled { alert = error.localizedDescription }
                // The CIA is still built; only the install failed, so not a green "done".
                item.status = Task.isCancelled ? .cancelled : .idle
            }
            item.transferProgress = nil
            item.work = nil
        }
    }

    /// Fetches every game's save from the 3DS and saves them as one zip on the Mac.
    func backupAllSaves() {
        guard let access = sdAccess, !items.isEmpty else { return }
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "3DS saves \(stamp).zip"
        panel.message = String(localized: "Waar wil je de back-up bewaren?")
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let games = items.map { ($0.rom, $0.uniqueId, $0.ndsSdPath, $0.gbaSave ?? $0.detectedSave) }
        backingUpSaves = true
        Task {
            defer { backingUpSaves = false }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("saves-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            var saved: [String] = [], missing: [String] = []
            var names: Set<String> = []
            for (rom, id, sdPath, saveType) in games {
                guard let id else {
                    missing.append(String(localized: "\(rom.url.deletingPathExtension().lastPathComponent): geen geldige unique ID"))
                    continue
                }
                do {
                    let pulled = try await SaveTransfer.pull(rom: rom, uniqueId: id, ndsSdPath: sdPath,
                                                             gbaSaveType: saveType, from: access)
                    let name = SaveBackup.uniqueName(pulled.fileName, uniqueId: id, taken: &names)
                    try Data(pulled.data).write(to: folder.appendingPathComponent(name))
                    saved.append(name)
                } catch {
                    missing.append("\(rom.url.deletingPathExtension().lastPathComponent): \(error.localizedDescription)")
                }
            }
            guard !saved.isEmpty else {
                alert = String(localized: "Geen saves gevonden.") + "\n" + missing.joined(separator: "\n")
                return
            }
            do {
                try await SaveBackup.zip(folder, to: target)
            } catch {
                alert = String(localized: "De back-up kon niet worden opgeslagen in \(target.lastPathComponent): \(error.localizedDescription)")
                return
            }
            var summary = String(localized: "\(saved.count) saves bewaard in \(target.lastPathComponent).")
            if !missing.isEmpty { summary += "\n\n" + String(localized: "Niet gevonden:") + "\n" + missing.joined(separator: "\n") }
            alert = summary
        }
    }

    /// Fetches the game's save from the 3DS and saves it on the Mac in emulator format.
    func pullSave(_ item: GameItem) {
        guard let access = sdAccess, let uniqueId = item.uniqueId else { return }
        item.savingBusy = true
        item.saveResult = nil
        Task {
            do {
                let pulled = try await SaveTransfer.pull(rom: item.rom, uniqueId: uniqueId, ndsSdPath: item.ndsSdPath,
                                                         gbaSaveType: item.gbaSave ?? item.detectedSave, from: access)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = pulled.fileName
                panel.message = String(localized: "Waar wil je de save bewaren?")
                if panel.runModal() == .OK, let url = panel.url {
                    try Data(pulled.data).write(to: url)
                    item.saveResult = SaveResult(ok: true, message: String(localized: "Save opgehaald van \(access.label): \(url.lastPathComponent)"),
                                                 notes: pulled.notes)
                }
            } catch {
                item.saveResult = SaveResult(ok: false, message: error.localizedDescription)
            }
            item.savingBusy = false
        }
    }

    /// Converts the item's emulator save and puts it on the 3DS (FTP or SD card) or in a chosen folder.
    func transferSave(_ item: GameItem, upload: Bool) {
        guard let saveURL = item.emulatorSave, let uniqueId = item.uniqueId else { return }
        var exportFolder: URL?
        if !upload {
            let panel = NSOpenPanel()
            panel.message = String(localized: "Kies de root van je SD-kaart, of een map om de bestanden in te zetten")
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            exportFolder = url
        }
        item.savingBusy = true
        item.saveResult = nil
        // The chosen folder may be a mounted card: the same way there, with a copy of what it replaces.
        let access: SdAccess? = exportFolder.map { SdCardAccess(root: $0) } ?? sdAccess
        let rom = item.rom, sdPath = item.ndsSdPath, title = item.shortTitle
        let knownType = item.gbaSave ?? item.detectedSave
        Task {
            do {
                // The save and the ROM are read off the main actor.
                let plan = try await Task.detached(priority: .userInitiated) { () throws -> SaveTransfer.Plan in
                    let save = try Array(Data(contentsOf: saveURL))
                    switch rom.system {
                    case .nds:
                        return try SaveTransfer.nds(save: save, romSdPath: sdPath)
                    case .gba:
                        let type = try knownType ?? GbaSaveType.detect(Array(Data(contentsOf: rom.url)))
                        return try SaveTransfer.gba(save: save, saveType: type, uniqueId: uniqueId, shortTitle: title)
                    case .gb:
                        return try SaveTransfer.gb(save: save, rom: Array(Data(contentsOf: rom.url)), uniqueId: uniqueId,
                                                   shortTitle: title)
                    }
                }.value
                let log: @Sendable (String) -> Void = { line in Task { @MainActor in item.log.append(line) } }
                guard let access else {
                    throw InjectorError("Stel ftpd in of koppel de SD-kaart (Instellingen → 3DS-verbinding).")
                }
                let placed = try await SaveTransfer.put(plan, to: access, log: log)
                let target = exportFolder?.lastPathComponent ?? access.label
                item.saveResult = SaveResult(ok: true, message: String(localized: "Save klaargezet naar \(target)"), notes: placed.notes,
                                             steps: placed.steps, fallback: placed.fallback,
                                             files: placed.files.map(\.sdPath))
            } catch {
                item.saveResult = SaveResult(ok: false, message: error.localizedDescription)
            }
            item.savingBusy = false
        }
    }

    func openRoms() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Kies ROMs of een map met ROMs")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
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
