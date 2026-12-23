import Foundation
import InjectorCore

/// The queue as saved between launches: per game its ROM and everything the user set.
struct SavedGame: Codable {
    var rom: URL
    var shortTitle, longTitle, publisher, uniqueIdText: String
    var iconImage, bannerImage, bannerSound, ipsPatch, emulatorSave: URL?
    var gbaSave: Int?
    var gbaScreen: String
    var gbaGhosting: Double
    var palette: String?
    var forceDmg: Bool
    var darkFilter, motionBlur: Bool?
    var ndsSdPath: String
    var dsSettings: DsGameSettings?
    var bannerStyle, labelArt, iconArt: String
    var bodyColor, borderStyle: String?
    var borderImage: URL?
}

struct SavedQueue: Codable {
    var games: [SavedGame]
    var selected: URL?
}

@MainActor
enum QueueStore {
    private static var file: URL { AppPaths.support.appendingPathComponent("queue.json") }

    /// Projects whose ROM was not there at launch (e.g. on a disk that is not connected). They are
    /// written back unchanged, so they return once the ROM is back.
    static var unresolved: [SavedGame] = []
    private static var lastWritten: Data?
    /// Off when the saved list could not be read and not be moved aside either: saving would destroy it.
    private static var canSave = true
    /// A failed save is reported once, not every half minute.
    private static var reportedFailure = false

    /// Projects not loaded because their ROM is missing, by file name.
    static var unresolvedNames: [String] { unresolved.map { $0.rom.lastPathComponent } }

    static func forgetUnresolved(_ model: AppModel) {
        unresolved = []
        save(model)
    }

    static func save(_ model: AppModel) {
        guard canSave else { return }
        let games = model.items.map { item in
            SavedGame(rom: item.rom.url, shortTitle: item.shortTitle, longTitle: item.longTitle, publisher: item.publisher,
                      uniqueIdText: item.uniqueIdText, iconImage: item.iconImage, bannerImage: item.bannerImage,
                      bannerSound: item.bannerSound, ipsPatch: item.ipsPatch, emulatorSave: item.emulatorSave,
                      gbaSave: item.gbaSave?.rawValue, gbaScreen: item.gbaScreen.rawValue, gbaGhosting: item.gbaGhosting,
                      palette: item.gbOptions.palette?.id, forceDmg: item.gbOptions.forceDmg,
                      darkFilter: item.gbOptions.darkFilter, motionBlur: item.gbOptions.motionBlur,
                      ndsSdPath: item.ndsSdPath, dsSettings: item.dsSettings, bannerStyle: item.bannerStyle.rawValue,
                      labelArt: item.labelArt.rawValue, iconArt: item.iconArt.rawValue,
                      bodyColor: item.bodyColor?.hex, borderStyle: item.borderStyle.rawValue, borderImage: item.borderImage)
        }
        let loaded = Set(model.items.map(\.rom.url))
        let kept = unresolved.filter { !loaded.contains($0.rom) }
        let queue = SavedQueue(games: games + kept, selected: model.selected?.rom.url)
        // Saved every half minute as well; only write when something changed.
        guard let data = try? JSONEncoder().encode(queue), data != lastWritten else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            lastWritten = data
            reportedFailure = false
        } catch {
            guard !reportedFailure else { return }
            reportedFailure = true
            model.alert = String(localized: "De projectlijst kon niet worden bewaard: \(error.localizedDescription)")
        }
    }

    /// Restores the saved queue. Games whose ROM is gone are kept aside in `unresolved`. A list that
    /// cannot be read (damaged, or from another version) is moved aside, never overwritten; the result
    /// is then what to tell the user.
    static func restore(into model: AppModel) -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let queue: SavedQueue
        do {
            let data = try Data(contentsOf: file)
            queue = try JSONDecoder().decode(SavedQueue.self, from: data)
            lastWritten = data
        } catch {
            return moveAside()
        }
        for game in queue.games {
            guard FileManager.default.fileExists(atPath: game.rom.path), let info = try? RomInfo.read(game.rom) else {
                unresolved.append(game)
                continue
            }
            model.items.append(item(from: game, rom: info))
        }
        model.selection = model.items.first { $0.rom.url == queue.selected }?.id ?? model.items.first?.id
        return nil
    }

    private static func moveAside() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let aside = file.deletingLastPathComponent()
            .appendingPathComponent("queue-unreadable \(formatter.string(from: Date())).json")
        do {
            try FileManager.default.moveItem(at: file, to: aside)
            return String(localized: "De projectlijst kon niet worden gelezen. CartForge begint met een lege lijst; de oude is bewaard als \(aside.path).")
        } catch {
            canSave = false
            return String(localized: "De projectlijst kon niet worden gelezen en ook niet opzij worden gezet. CartForge bewaart je projecten nu niet, zodat het bestand niet wordt overschreven: \(file.path).")
        }
    }

    /// The saved project of a ROM that was missing at launch, now that it is added again.
    static func takeUnresolved(_ rom: RomInfo) -> GameItem? {
        guard let index = unresolved.firstIndex(where: { $0.rom.path == rom.url.path }) else { return nil }
        return item(from: unresolved.remove(at: index), rom: rom)
    }

    /// A project with its saved settings. Files that are not there now stay set (their disk may come
    /// back); `GameItem.blocker` stops a build without them.
    private static func item(from game: SavedGame, rom info: RomInfo) -> GameItem {
        let item = GameItem(rom: info, restoring: true)
        item.shortTitle = game.shortTitle
        item.longTitle = game.longTitle
        item.publisher = game.publisher
        item.uniqueIdText = game.uniqueIdText
        item.iconImage = game.iconImage
        item.bannerImage = game.bannerImage
        item.bannerSound = game.bannerSound
        item.ipsPatch = game.ipsPatch
        item.emulatorSave = game.emulatorSave
        item.gbaSave = game.gbaSave.flatMap(GbaSaveType.init(rawValue:))
        item.gbaScreen = GbaScreen(rawValue: game.gbaScreen) ?? .vc
        item.gbaGhosting = game.gbaGhosting
        item.gbOptions.palette = GbPalette.presets.first { $0.id == game.palette }
        item.gbOptions.forceDmg = game.forceDmg
        item.gbOptions.darkFilter = game.darkFilter
        item.gbOptions.motionBlur = game.motionBlur
        item.ndsSdPath = game.ndsSdPath
        item.dsSettings = game.dsSettings ?? DsGameSettings()
        item.bannerStyle = BannerStyle(rawValue: game.bannerStyle) ?? item.bannerStyle
        // A 3D choice without a model (YANBF's flat plane is no longer offered) falls back.
        if item.bannerStyle == .model3D && BannerTemplates.get(info.system) == nil {
            item.bannerStyle = info.system == .nds ? .dsTile : .cartridge
        }
        item.labelArt = ArtChoice(rawValue: game.labelArt) ?? item.labelArt
        item.iconArt = ArtChoice(rawValue: game.iconArt) ?? item.iconArt
        item.bodyColor = game.bodyColor.flatMap(ColorRGB.init(hex:))
        item.borderStyle = game.borderStyle.flatMap(BorderStyle.init(rawValue:)) ?? .original
        item.borderImage = game.borderImage
        item.finishRestoring()
        return item
    }
}
