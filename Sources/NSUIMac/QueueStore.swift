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
}

struct SavedQueue: Codable {
    var games: [SavedGame]
    var selected: URL?
}

@MainActor
enum QueueStore {
    private static var file: URL { AppPaths.support.appendingPathComponent("queue.json") }

    static func save(_ model: AppModel) {
        let games = model.items.map { item in
            SavedGame(rom: item.rom.url, shortTitle: item.shortTitle, longTitle: item.longTitle, publisher: item.publisher,
                      uniqueIdText: item.uniqueIdText, iconImage: item.iconImage, bannerImage: item.bannerImage,
                      bannerSound: item.bannerSound, ipsPatch: item.ipsPatch, emulatorSave: item.emulatorSave,
                      gbaSave: item.gbaSave?.rawValue, gbaScreen: item.gbaScreen.rawValue, gbaGhosting: item.gbaGhosting,
                      palette: item.gbOptions.palette?.id, forceDmg: item.gbOptions.forceDmg,
                      darkFilter: item.gbOptions.darkFilter, motionBlur: item.gbOptions.motionBlur,
                      ndsSdPath: item.ndsSdPath, dsSettings: item.dsSettings, bannerStyle: item.bannerStyle.rawValue,
                      labelArt: item.labelArt.rawValue, iconArt: item.iconArt.rawValue)
        }
        let queue = SavedQueue(games: games, selected: model.selected?.rom.url)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(queue) { try? data.write(to: file, options: .atomic) }
    }

    /// Restores the saved queue; games whose ROM is gone are skipped.
    static func restore(into model: AppModel) {
        guard let data = try? Data(contentsOf: file),
              let queue = try? JSONDecoder().decode(SavedQueue.self, from: data) else { return }
        let existing = { (url: URL?) in url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
        for game in queue.games where FileManager.default.fileExists(atPath: game.rom.path) {
            guard let info = try? RomInfo.read(game.rom) else { continue }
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
            model.items.append(item)
        }
        model.selection = model.items.first { $0.rom.url == queue.selected }?.id ?? model.items.first?.id
    }
}
