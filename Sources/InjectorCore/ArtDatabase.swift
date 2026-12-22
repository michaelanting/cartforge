import Foundation

/// Recognizes a ROM by checksum in libretro's No-Intro database and fetches its box art, title
/// screen and in-game shot from libretro-thumbnails. DS games also fall back to GameTDB by code.
public enum ArtDatabase {
    public struct Match: Sendable, Equatable {
        /// The No-Intro name, e.g. "Pokemon - Emerald Version (USA, Europe)"; nil when only
        /// GameTDB had a cover.
        public let name: String?
        public var boxArt: URL?
        public var titleScreen: URL?
        public var snapshot: URL?
        /// The sharpest cover there is, for large display: GameTDB's HQ cover for DS (about 1800 px),
        /// else the box art.
        public var cover: URL?

        public var hasArt: Bool { boxArt != nil || titleScreen != nil || snapshot != nil }
    }

    private static let datBase = "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/no-intro/"
    private static let thumbBase = "https://raw.githubusercontent.com/libretro-thumbnails/"

    /// No-Intro systems to search, in order, with their thumbnail repository.
    private static func systems(for system: GameSystem) -> [(dat: String, repo: String)] {
        switch system {
        case .gb: [("Nintendo - Game Boy Color", "Nintendo_-_Game_Boy_Color"),
                   ("Nintendo - Game Boy", "Nintendo_-_Game_Boy")]
        case .gba: [("Nintendo - Game Boy Advance", "Nintendo_-_Game_Boy_Advance")]
        case .nds: [("Nintendo - Nintendo DS", "Nintendo_-_Nintendo_DS")]
        }
    }

    private static var cache: URL { AppPaths.support.appendingPathComponent("art", isDirectory: true) }

    /// One session for all lookups (a session per request is never released).
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    /// Finds the game and downloads whatever art exists; nil when it is not in the database.
    public static func lookup(_ rom: RomInfo) async -> Match? {
        let crc: UInt32? = (try? Data(contentsOf: rom.url, options: .alwaysMapped)).map { Crc32.of($0) }
        for system in systems(for: rom.system) {
            guard let index = await datIndex(system.dat) else { continue }
            let name = crc.flatMap { index.byCrc[$0] } ?? preferredRegion(index.bySerial[rom.gameCode] ?? [], gameCode: rom.gameCode)
            guard let name else { continue }
            var match = Match(name: name)
            match.boxArt = await thumbnail(repo: system.repo, kind: "Named_Boxarts", name: name)
            match.titleScreen = await thumbnail(repo: system.repo, kind: "Named_Titles", name: name)
            match.snapshot = await thumbnail(repo: system.repo, kind: "Named_Snaps", name: name)
            match.cover = rom.system == .nds ? await gameTdbCover(rom.gameCode, quality: "coverHQ") ?? match.boxArt : match.boxArt
            if rom.system == .nds, match.boxArt == nil {
                match.boxArt = await gameTdbCover(rom.gameCode)
            }
            return match
        }
        if rom.system == .nds, let cover = await gameTdbCover(rom.gameCode) {
            let hq = await gameTdbCover(rom.gameCode, quality: "coverHQ")
            return Match(name: nil, boxArt: cover, cover: hq ?? cover)
        }
        return nil
    }

    // MARK: - DAT

    private struct DatIndex {
        var byCrc: [UInt32: String] = [:]
        var bySerial: [String: [String]] = [:]
    }

    /// Of several games with the same serial, the one whose region fits the game code's last letter.
    static func preferredRegion(_ names: [String], gameCode: String) -> String? {
        let regions: [Character: [String]] = [
            "E": ["USA"], "P": ["Europe"], "J": ["Japan"], "D": ["Germany", "Europe"], "F": ["France", "Europe"],
            "I": ["Italy", "Europe"], "S": ["Spain", "Europe"], "H": ["Netherlands", "Europe"], "K": ["Korea"],
            "U": ["Australia", "Europe"], "C": ["China"],
        ]
        guard let letter = gameCode.last, let wanted = regions[letter] else { return names.first }
        for region in wanted {
            if let name = names.first(where: { $0.contains("(\(region)") || $0.contains(", \(region)") }) { return name }
        }
        return names.first
    }

    private static let indexes = IndexCache()

    /// Parsed DATs, and the loads in progress: dropping many ROMs at once asks for the same DAT many
    /// times, and all of them wait for one download.
    private actor IndexCache {
        var loads: [String: Task<DatIndex?, Never>] = [:]
        func index(_ name: String) async -> DatIndex? {
            if let load = loads[name] { return await load.value }
            let load = Task { await ArtDatabase.loadDatIndex(name) }
            loads[name] = load
            let index = await load.value
            if index == nil { loads[name] = nil }  // try again next time
            return index
        }
    }

    private static func datIndex(_ name: String) async -> DatIndex? { await indexes.index(name) }

    /// The parsed DAT, downloaded at most once a month.
    private static func loadDatIndex(_ name: String) async -> DatIndex? {
        let file = cache.appendingPathComponent("db/\(name).dat")
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { Date().timeIntervalSince($0) } ?? .infinity
        if age > 30 * 24 * 3600,
           let url = URL(string: datBase + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name) + ".dat"),
           let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return makeIndex(text)
    }

    /// clrmamepro DAT: `game ( name "..." ... rom ( ... crc XXXXXXXX ... serial "XXXX" ) )`.
    static func parseDat(_ text: String) -> (byCrc: [UInt32: String], bySerial: [String: [String]]) {
        var crcs: [UInt32: String] = [:]
        var serials: [String: [String]] = [:]
        var current: String?
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("name \""), let name = quoted(trimmed, after: "name ") {
                current = name
            } else if trimmed.hasPrefix("rom ("), let name = current {
                if let crcText = token(trimmed, after: " crc "), let crc = UInt32(crcText, radix: 16) {
                    crcs[crc] = crcs[crc] ?? name
                }
                if let serial = quoted(trimmed, after: "serial "), !(serials[serial] ?? []).contains(name) {
                    serials[serial, default: []].append(name)
                }
            } else if trimmed.hasPrefix("serial \""), let name = current, let serial = quoted(trimmed, after: "serial "),
                      !(serials[serial] ?? []).contains(name) {
                serials[serial, default: []].append(name)
            }
        }
        return (crcs, serials)
    }

    private static func makeIndex(_ text: String) -> DatIndex {
        let parsed = parseDat(text)
        return DatIndex(byCrc: parsed.byCrc, bySerial: parsed.bySerial)
    }

    private static func quoted(_ line: String, after key: String) -> String? {
        guard let range = line.range(of: key + "\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func token(_ line: String, after key: String) -> String? {
        guard let range = line.range(of: key) else { return nil }
        return line[range.upperBound...].split(separator: " ").first.map(String.init)
    }

    // MARK: - Images

    /// libretro-thumbnails file name: these characters become "_".
    static func thumbnailName(_ name: String) -> String {
        String(name.map { "&*/:`<>?\\|\"".contains($0) ? "_" : $0 })
    }

    private static func thumbnail(repo: String, kind: String, name: String) async -> URL? {
        let fileName = thumbnailName(name) + ".png"
        let local = cache.appendingPathComponent("\(repo)/\(kind)/\(fileName)")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        let path = "\(repo)/master/\(kind)/\(fileName)"
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["&", "+", ","])),
              let url = URL(string: thumbBase + encoded) else { return nil }
        return await download(url, to: local)
    }

    private static func gameTdbCover(_ gameCode: String, quality: String = "coverM") async -> URL? {
        // The code comes from the ROM header and goes into a URL and a cache path: letters and digits only.
        guard gameCode.count == 4, gameCode.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        let regions: [Character: String] = ["D": "DE", "E": "US", "F": "FR", "H": "NL", "I": "IT", "J": "JA",
                                            "K": "KO", "S": "ES", "U": "AU"]
        let region = regions[gameCode.last!] ?? "EN"
        for folder in region == "EN" ? ["EN"] : [region, "EN"] {
            let local = cache.appendingPathComponent("gametdb/\(quality)-\(folder)-\(gameCode).jpg")
            if FileManager.default.fileExists(atPath: local.path) { return local }
            if let url = URL(string: "https://art.gametdb.com/ds/\(quality)/\(folder)/\(gameCode).jpg"),
               let saved = await download(url, to: local) {
                return saved
            }
        }
        return nil
    }

    private static func download(_ url: URL, to local: URL) async -> URL? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: local)) != nil ? local : nil
    }
}

/// CRC-32 (IEEE), as No-Intro DATs list it.
enum Crc32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { crc, _ in crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
    }

    static func of(_ data: [UInt8]) -> UInt32 { of(Data(data)) }

    static func of(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            table.withUnsafeBufferPointer { table in
                for byte in buffer { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
            }
        }
        return ~crc
    }
}
