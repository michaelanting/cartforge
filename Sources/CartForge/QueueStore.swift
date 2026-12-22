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

    /// Projects not loaded because their ROM is missing, by file name.
    static var unresolvedNames: [String] { unresolved.map { $0.rom.lastPathComponent } }

    static func forgetUnresolved(_ model: AppModel) {
        unresolved = []
        save(model)
    }

    static func save(_ model: AppModel) {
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
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: file, options: .atomic)) != nil { lastWritten = data }
    }

    /// Restores the saved queue. Games whose ROM is gone are kept aside in `unresolved`.
    static func restore(into model: AppModel) {
        guard let data = try? Data(contentsOf: file),
              let queue = try? JSONDecoder().decode(SavedQueue.self, from: data) else { return }
        lastWritten = data
        let existing = { (url: URL?) in url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
        for game in queue.games {
            guard FileManager.default.fileExists(atPath: game.rom.path), let info = try? RomInfo.read(game.rom) else {
                unresolved.append(game)
                continue
            }
            let item = GameItem(rom: info, restoring: true)
            item.shortTitle = game.shortTitle
            item.longTitle = game.longTitle
            item.publisher = game.publisher
            item.uniqueIdText = game.uniqueIdText
            item.iconImage = existing(game.iconImage)
            item.bannerImage = existing(game.bannerImage)
            item.bannerSound = existing(game.bannerSound)
            item.ipsPatch = existing(game.ipsPatch)
            item.emulatorSave = existing(game.emulatorSave)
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
            item.borderImage = existing(game.borderImage)
            model.items.append(item)
        }
        model.selection = model.items.first { $0.rom.url == queue.selected }?.id ?? model.items.first?.id
    }
}
