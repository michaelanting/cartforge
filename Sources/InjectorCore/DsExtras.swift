import Foundation

/// Per-game nds-bootstrap settings for a DS forwarder, as NTR_Forwarder reads them from
/// sd:/_nds/ntr-forwarder/gamesettings/<rom file>.ini. -1 keeps the forwarder's default.
public struct DsGameSettings: Codable, Equatable, Sendable {
    /// -1 default, 0 DS mode, 1 auto, 2 DSi mode.
    public var dsiMode = -1
    /// -1 default, 0 67 MHz (DS), 1 133 MHz (DSi).
    public var boostCpu = -1
    /// -1 default, 0 DS mode, 1 DSi mode.
    public var boostVram = -1
    /// -1 default, 0 off, 1 on, 2 forced. Needs the widescreen pack on the SD card.
    public var widescreen = -1

    public init() {}

    public var isDefault: Bool { self == DsGameSettings() }

    /// The forwarder's settings file for a ROM at `romSdPath`.
    public static func sdPath(forRom romSdPath: String) -> String {
        "/_nds/ntr-forwarder/gamesettings/\((FtpUpload.remotePath(forSdPath: romSdPath) as NSString).lastPathComponent).ini"
    }

    public var iniText: String {
        """
        [GAMESETTINGS]
        DSI_MODE = \(dsiMode)
        BOOST_CPU = \(boostCpu)
        BOOST_VRAM = \(boostVram)
        WIDESCREEN = \(widescreen)

        """
    }

    /// Whether `data` is a settings file as `iniText` writes it. One that was changed on the 3DS
    /// (NTR_Forwarder's own menu) looks different and is the user's.
    static func isOwnFile(_ data: [UInt8]) -> Bool {
        let pattern = #"^\[GAMESETTINGS\]\nDSI_MODE = -?\d+\nBOOST_CPU = -?\d+\nBOOST_VRAM = -?\d+\nWIDESCREEN = -?\d+\n$"#
        return String(decoding: data, as: UTF8.self).range(of: pattern, options: .regularExpression) != nil
    }

    /// Puts the settings of the ROM at `romSdPath` on the SD card. Default settings need no file, but
    /// they do replace one that CartForge wrote earlier; otherwise the old settings would stay on.
    public func put(forRom romSdPath: String, to access: SdAccess, log: @escaping @Sendable (String) -> Void) async throws {
        let path = Self.sdPath(forRom: romSdPath)
        let text = Array(iniText.utf8)
        if isDefault {
            guard let current = try await access.getIfPresent(path), current != text, Self.isOwnFile(current) else { return }
        }
        try await access.put(text, at: path, log: log)
    }
}

/// TWiLight Menu++'s widescreen pack: per-game patches that let DS games use the 3DS's wide top
/// screen. NTR_Forwarder reads it from sd:/_nds/ntr-forwarder/widescreen.pck.
public enum WidescreenPack {
    private static let latestRelease = URL(string: "https://api.github.com/repos/DS-Homebrew/TWiLightMenu/releases/latest")!
    static let member = "_nds/TWiLightMenu/extras/widescreen.pck"
    public static let sdPath = "/_nds/ntr-forwarder/widescreen.pck"

    public static func install(to access: SdAccess, log: @escaping @Sendable (String) -> Void,
                               progress: (@Sendable (Double) -> Void)? = nil) async throws {
        log(String(localized: "Nieuwste TWiLight Menu++ zoeken…"))
        let (data, _) = try await URLSession.shared.data(from: latestRelease)
        guard let release = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = release["assets"] as? [[String: Any]],
              let asset = assets.first(where: { ($0["name"] as? String) == "TWiLightMenu-3DS.7z" }),
              let urlText = asset["browser_download_url"] as? String, let url = URL(string: urlText) else {
            throw InjectorError("TWiLightMenu-3DS.7z niet gevonden in de laatste release van TWiLight Menu++.")
        }
        log(String(localized: "Downloaden: TWiLightMenu-3DS.7z (\(release["tag_name"] as? String ?? "?"))…"))
        let (archive, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw InjectorError("Download mislukt.") }
        // URLSession leaves the download in a temporary folder; the caller has to remove it.
        defer { try? FileManager.default.removeItem(at: archive) }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("twlm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let tar = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xf", archive.path, "-C", work.path, member])
        let pack = work.appendingPathComponent(member)
        guard tar.status == 0, FileManager.default.fileExists(atPath: pack.path) else {
            throw InjectorError("widescreen.pck niet gevonden in TWiLight Menu++.")
        }
        try await access.put(pack, at: sdPath, log: log, progress: progress)
    }
}

/// Titles installed on the 3DS's SD card: each has a folder
/// "Nintendo 3DS/<ID0>/<ID1>/title/00040000/<low title ID>".
public enum InstalledTitles {
    /// Unique IDs of installed applications (title ID high 00040000).
    public static func uniqueIds(on access: SdAccess) async throws -> Set<UInt32> {
        let isId = { (name: String) in name.count == 32 && name.allSatisfy(\.isHexDigit) }
        guard let id0 = try await access.list("/Nintendo 3DS").first(where: isId) else {
            throw InjectorError("Geen map \"Nintendo 3DS\" gevonden op de SD-kaart.")
        }
        var ids = Set<UInt32>()
        for id1 in try await access.list("/Nintendo 3DS/\(id0)").filter(isId) {
            let folder = "/Nintendo 3DS/\(id0)/\(id1)/title/00040000"
            for name in (try? await access.list(folder)) ?? [] {
                if name.count == 8, let low = UInt32(name, radix: 16) { ids.insert(low >> 8) }
            }
        }
        return ids
    }
}

/// YANBF's bootstrap.cia (GPL-2.0-or-later), downloaded from YANBF's release when needed instead of
/// being bundled, and cached in Application Support. It is a title that FBI installs on the 3DS, so
/// it is pinned to the YANBF version of the bundled forwarder.elf and checked against its SHA-256.
public enum BootstrapCia {
    /// Same version as `YANBF_VERSION` in scripts/fetch-tools.sh; update both together.
    static let version = "v1.6.3"
    static let sha256 = "da954fc7074f6ef8fb17d2dd8e7d387baf64b08affbb2d13c2016a62edf2a5bd"
    private static let url = URL(string: "https://github.com/YANBForwarder/YANBF/releases/download/\(version)/bootstrap.cia")!

    public static var cached: URL { AppPaths.support.appendingPathComponent("downloads/bootstrap.cia") }

    private static func isValid(_ file: URL) -> Bool {
        (try? Data(contentsOf: file)).map { Array($0).sha256.hex == sha256 } ?? false
    }

    public static func ensure(log: @escaping @Sendable (String) -> Void) async throws -> URL {
        if isValid(cached) { return cached }
        log(String(localized: "bootstrap.cia \(version) downloaden van YANBF…"))
        let (file, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw InjectorError("Download mislukt.") }
        // URLSession leaves the download in a temporary folder; the caller has to remove it.
        defer { try? FileManager.default.removeItem(at: file) }
        guard isValid(file) else {
            throw InjectorError("bootstrap.cia klopt niet met de verwachte checksum; niets geïnstalleerd.")
        }
        try FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: cached.path) { try FileManager.default.removeItem(at: cached) }
        try FileManager.default.moveItem(at: file, to: cached)
        return cached
    }
}
