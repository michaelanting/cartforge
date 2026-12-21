import Foundation
import InjectorCore

/// Settings new games of a system start with. nil keeps the app's own choice.
struct SystemDefaults: Codable, Equatable {
    var bannerStyle: String?
    var gbaScreen: String?
    var gbaGhosting: Double?
    var gbPalette: String?
    var gbDarkFilter: Bool?
    var gbMotionBlur: Bool?

    private static let key = "systemDefaults"

    static func load() -> [String: SystemDefaults] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let map = try? JSONDecoder().decode([String: SystemDefaults].self, from: data) else { return [:] }
        return map
    }

    static func save(_ map: [String: SystemDefaults]) {
        if let data = try? JSONEncoder().encode(map) { UserDefaults.standard.set(data, forKey: key) }
    }
}

@MainActor
extension GameItem {
    /// Applies the system's defaults to a newly added game.
    func applyDefaults(_ defaults: SystemDefaults) {
        if let style = defaults.bannerStyle.flatMap(BannerStyle.init(rawValue:)),
           style != .model3D || BannerTemplates.get(rom.system) != nil {
            bannerStyle = style
        }
        switch rom.system {
        case .gba:
            if let screen = defaults.gbaScreen.flatMap(GbaScreen.init(rawValue:)) { gbaScreen = screen }
            if let ghosting = defaults.gbaGhosting { gbaGhosting = ghosting }
        case .gb:
            if let palette = defaults.gbPalette { gbOptions.palette = GbPalette.presets.first { $0.id == palette } }
            gbOptions.darkFilter = defaults.gbDarkFilter ?? gbOptions.darkFilter
            gbOptions.motionBlur = defaults.gbMotionBlur ?? gbOptions.motionBlur
        case .nds:
            break
        }
    }

    /// This game's settings as defaults for its system.
    var settingsAsDefaults: SystemDefaults {
        SystemDefaults(bannerStyle: bannerStyle.rawValue,
                       gbaScreen: rom.system == .gba ? gbaScreen.rawValue : nil,
                       gbaGhosting: rom.system == .gba ? gbaGhosting : nil,
                       gbPalette: rom.system == .gb ? gbOptions.palette?.id : nil,
                       gbDarkFilter: rom.system == .gb ? gbOptions.darkFilter : nil,
                       gbMotionBlur: rom.system == .gb ? gbOptions.motionBlur : nil)
    }
}
