import Foundation

/// Remembers which unique ID each built game got, so two games never share an ID (the second
/// would replace the first on the 3DS) and a rebuild keeps updating the same title.
public enum IdRegistry {
    private static let lock = NSLock()
    private static var file: URL { AppPaths.support.appendingPathComponent("unique-ids.json") }

    /// The registry key of a ROM: system, game code and a checksum of its contents, so the same
    /// game keeps its ID under another file name (a ROM hack has other contents, so its own ID).
    public static func key(for rom: RomInfo) -> String {
        "\(rom.system.rawValue):\(rom.gameCode):\(String(format: "%08X", contentChecksum(rom.url)))"
    }

    /// The key older versions used (file name instead of checksum), to keep their IDs.
    static func legacyKey(for rom: RomInfo) -> String {
        "\(rom.system.rawValue):\(rom.gameCode):\(rom.url.lastPathComponent)"
    }

    private static let checksums = ChecksumCache()

    /// CRC-32 of the ROM file, cached by path, size and date (DS ROMs are large). A file that cannot
    /// be read gives 0 and is not cached; a cached 0 (from an older version's read error) is redone.
    static func contentChecksum(_ url: URL) -> UInt32 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let stamp = "\(url.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        if let known = checksums.get(stamp), known != 0 { return known }
        guard let crc = try? Crc32.ofFile(url) else { return 0 }
        checksums.set(stamp, crc)
        return crc
    }

    private static func load() -> [String: UInt32] {
        guard let data = try? Data(contentsOf: file),
              let map = try? JSONDecoder().decode([String: UInt32].self, from: data) else { return [:] }
        return map
    }

    /// The ID this game had before, else its hash-based ID moved past IDs other games use: built
    /// games, and `avoiding` (the projects in the list, which may not be built yet).
    public static func suggestedId(for rom: RomInfo, avoiding taken: Set<UInt32> = []) -> UInt32 {
        // The checksum may read the whole ROM: never while holding the lock.
        let key = key(for: rom)
        lock.lock()
        defer { lock.unlock() }
        var map = load()
        if let known = map[key] { return known }
        // Moved over from an older version, which keyed by file name.
        if let legacy = map[legacyKey(for: rom)] {
            map[key] = legacy
            save(map)
            return legacy
        }
        let used = Set(map.filter { $0.key != key }.values).union(taken)
        let range = BuildJob.validUniqueIdRange(for: rom.system)
        var id = BuildJob.defaultUniqueId(for: rom)
        for _ in 0..<(range.count) where used.contains(id) {
            id = id == range.upperBound ? range.lowerBound : id + 1
        }
        return id
    }

    /// The file name of another game built with this ID, if any.
    public static func otherGame(using id: UInt32, besides rom: RomInfo) -> String? {
        let key = key(for: rom)
        lock.lock()
        defer { lock.unlock() }
        return load().first { !isSameGame($0.key, rom, key: key) && $0.value == id }
            .map { String($0.key.split(separator: ":", maxSplits: 2).last ?? "") }
            .map { $0.count == 8 && $0.allSatisfy(\.isHexDigit) ? String(localized: "een andere ROM (CRC \($0))") : $0 }
    }

    /// Whether this game was built before with this ID (so a title with it on the 3DS is this game).
    public static func isRecorded(_ rom: RomInfo, id: UInt32) -> Bool {
        let key = key(for: rom)
        lock.lock()
        defer { lock.unlock() }
        return load().contains { isSameGame($0.key, rom, key: key) && $0.value == id }
    }

    /// Whether a registry key belongs to this game: the same system and game code, and either the
    /// same contents (checksum key) or an older file-name key, which had no checksum to compare.
    static func isSameGame(_ entry: String, _ rom: RomInfo, key: String? = nil) -> Bool {
        let parts = entry.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == rom.system.rawValue, parts[1] == rom.gameCode else { return false }
        let isChecksum = parts[2].count == 8 && parts[2].allSatisfy(\.isHexDigit)
        return !isChecksum || entry == (key ?? Self.key(for: rom))
    }

    /// Stores the ID a game was built with.
    static func record(_ rom: RomInfo, id: UInt32) {
        let key = key(for: rom)
        lock.lock()
        defer { lock.unlock() }
        var map = load()
        map[key] = id
        save(map)
    }

    private static func save(_ map: [String: UInt32]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) { try? data.write(to: file, options: .atomic) }
    }
}

/// Checksums by path, size and date, kept on disk so a launch does not read every ROM again.
private final class ChecksumCache: @unchecked Sendable {
    private var values: [String: UInt32]
    private let lock = NSLock()
    private var file: URL { AppPaths.support.appendingPathComponent("checksums.json") }

    init() {
        values = (try? JSONDecoder().decode([String: UInt32].self,
                                            from: Data(contentsOf: AppPaths.support.appendingPathComponent("checksums.json")))) ?? [:]
    }

    func get(_ key: String) -> UInt32? { lock.lock(); defer { lock.unlock() }; return values[key] }

    /// Written under the lock, so an older snapshot can never overwrite a newer one.
    func set(_ key: String, _ value: UInt32) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(values) { try? data.write(to: file, options: .atomic) }
    }
}
