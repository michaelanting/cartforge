import Foundation

/// Remembers which unique ID each built game got, so two games never share an ID (the second
/// would replace the first on the 3DS) and a rebuild keeps updating the same title.
public enum IdRegistry {
    private static let lock = NSLock()
    private static var file: URL { AppPaths.support.appendingPathComponent("unique-ids.json") }

    /// The registry key of a ROM: system, game code and file name.
    public static func key(for rom: RomInfo) -> String {
        "\(rom.system.rawValue):\(rom.gameCode):\(rom.url.lastPathComponent)"
    }

    private static func load() -> [String: UInt32] {
        guard let data = try? Data(contentsOf: file),
              let map = try? JSONDecoder().decode([String: UInt32].self, from: data) else { return [:] }
        return map
    }

    /// The ID this game had before, else its hash-based ID moved past IDs other games use.
    public static func suggestedId(for rom: RomInfo) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        let map = load()
        let key = key(for: rom)
        if let known = map[key] { return known }
        let used = Set(map.filter { $0.key != key }.values)
        let range = BuildJob.validUniqueIdRange(for: rom.system)
        var id = BuildJob.defaultUniqueId(for: rom)
        for _ in 0..<(range.count) where used.contains(id) {
            id = id == range.upperBound ? range.lowerBound : id + 1
        }
        return id
    }

    /// The file name of another game built with this ID, if any.
    public static func otherGame(using id: UInt32, besides rom: RomInfo) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let key = key(for: rom)
        return load().first { $0.key != key && $0.value == id }
            .map { String($0.key.split(separator: ":", maxSplits: 2).last ?? "") }
    }

    /// Stores the ID a game was built with.
    static func record(_ rom: RomInfo, id: UInt32) {
        lock.lock()
        defer { lock.unlock() }
        var map = load()
        map[key(for: rom)] = id
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) { try? data.write(to: file, options: .atomic) }
    }
}
