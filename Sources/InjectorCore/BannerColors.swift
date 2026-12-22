import Foundation

/// An sRGB colour as stored in textures and in the queue.
public struct ColorRGB: Codable, Hashable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r; self.g = g; self.b = b
    }

    /// `#RRGGBB` or `RRGGBB`; nil for anything else.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(r: UInt8(value >> 16), g: UInt8(value >> 8 & 0xFF), b: UInt8(value & 0xFF))
    }

    public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
}

/// A console shell colour the user can pick for the 3D banner and the border.
public struct ShellColor: Identifiable, Hashable, Sendable {
    public enum Group: String, Sendable, CaseIterable {
        case official, special
    }

    public let id: String
    public let name: String
    public let color: ColorRGB
    public let group: Group
}

/// Shell colours of the Game Boy Color, measured from photos of real consoles. Names describe the
/// colour; character and brand editions are left out.
public enum ShellColors {
    public static let gbc: [ShellColor] = [
        shell("berry", String(localized: "Berry"), "#C3283C", .official),
        shell("grape", String(localized: "Grape"), "#682BAA", .official),
        shell("kiwi", String(localized: "Kiwi"), "#83E015", .official),
        shell("dandelion", String(localized: "Dandelion"), "#F7C239", .official),
        shell("teal", String(localized: "Teal"), "#047E8D", .official),
        shell("atomic-purple", String(localized: "Atomic Purple"), "#C29FCB", .official),
        shell("clear-black", String(localized: "Transparant zwart"), "#5C5150", .special),
        shell("clear-ice", String(localized: "Transparant ijs"), "#E2E6E9", .special),
        shell("clear-orange", String(localized: "Transparant oranje"), "#FF901F", .special),
        shell("clear-pink", String(localized: "Transparant roze"), "#FE5BA2", .special),
        shell("clear-green", String(localized: "Transparant groen"), "#67E15C", .special),
        shell("clear-blue", String(localized: "Transparant blauw"), "#3C7BE1", .special),
        shell("ice-blue", String(localized: "IJsblauw"), "#B9D6E0", .special),
        shell("water-blue", String(localized: "Waterblauw"), "#52A2F8", .special),
        shell("midnight-blue", String(localized: "Middernachtblauw"), "#4A2FDA", .special),
        shell("indigo", String(localized: "Indigo"), "#5037B8", .special),
        shell("gold-silver", String(localized: "Goud en zilver"), "#C2C096", .special),
        shell("silver", String(localized: "Zilver"), "#EDF0F4", .special),
        shell("white", String(localized: "Wit"), "#EBEBEC", .special),
        shell("yellow", String(localized: "Geel"), "#FFDE12", .special),
        shell("orange", String(localized: "Oranje"), "#FD7D2A", .special),
        shell("light-pink", String(localized: "Lichtroze"), "#FCDDF5", .special),
        shell("pink", String(localized: "Roze"), "#EFB8CF", .special),
        shell("dark-green", String(localized: "Donkergroen"), "#408C41", .special),
        shell("dmg-grey", String(localized: "Game Boy-grijs"), "#C4C2BC", .special),
    ]

    private static func shell(_ id: String, _ name: String, _ hex: String, _ group: ShellColor.Group) -> ShellColor {
        ShellColor(id: id, name: name, color: ColorRGB(hex: hex)!, group: group)
    }
}
