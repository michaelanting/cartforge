import Foundation

/// RocketRobz's "DS Game Forwarder pack" (nds-bootstrap and sdcard.nds in sd:/_nds/), which the
/// forwarders start. Downloaded from its GitHub release and copied to the SD card; settings
/// files that are already there are kept.
public enum ForwarderPack {
    private static let latestRelease = URL(string: "https://api.github.com/repos/RocketRobz/NTR_Forwarder/releases/latest")!

    public static func install(to access: SdAccess, log: @escaping @Sendable (String) -> Void) async throws {
        log(String(localized: "Nieuwste DS Game Forwarder pack zoeken…"))
        let (releaseData, _) = try await URLSession.shared.data(from: latestRelease)
        guard let release = try JSONSerialization.jsonObject(with: releaseData) as? [String: Any],
              let assets = release["assets"] as? [[String: Any]],
              let asset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".7z") == true }),
              let urlText = asset["browser_download_url"] as? String, let url = URL(string: urlText) else {
            throw InjectorError("Geen Forwarder pack gevonden in de laatste release van RocketRobz/NTR_Forwarder.")
        }
        let tag = release["tag_name"] as? String ?? "?"
        log(String(localized: "Downloaden: \(asset["name"] as? String ?? "pack") (\(tag))…"))
        let (archive, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw InjectorError("Download mislukt.") }
        // URLSession leaves the download in a temporary folder; the caller has to remove it.
        defer { try? FileManager.default.removeItem(at: archive) }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fwdpack-\(UUID().uuidString)")
        let extracted = work.appendingPathComponent("x")
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try untar(archive, into: extracted)

        guard let root = try FileManager.default.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)
            .first(where: { $0.lastPathComponent.lowercased().hasPrefix("for sd card root") }) else {
            throw InjectorError("De pack heeft geen map \"for SD Card root\".")
        }
        let files = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        for file in files.sorted(by: { $0.path < $1.path }) {
            let relative = String(file.path.dropFirst(root.path.count))
            let sdPath = relative.hasPrefix("/") ? relative : "/" + relative
            // The pack only belongs in /_nds/. Anything else (e.g. /boot.firm or /luma/) would run
            // when the 3DS starts, so it is never copied, whatever a future release contains.
            guard sdPath.hasPrefix("/_nds/"), !sdPath.split(separator: "/").contains("..") else {
                log(String(localized: "Overgeslagen (buiten /_nds/): \(sdPath)"))
                continue
            }
            if file.pathExtension.lowercased() == "ini" {
                let folder = (sdPath as NSString).deletingLastPathComponent
                if let existing = try? await access.list(folder), existing.contains(file.lastPathComponent) {
                    log(String(localized: "Bestaat al, overgeslagen: \(sdPath)"))
                    continue
                }
            }
            try await access.put(file, at: sdPath, log: log)
        }
        log(String(localized: "Forwarder pack \(tag) staat op de SD-kaart."))
    }

    private static func untar(_ archive: URL, into folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xf", archive.path, "-C", folder.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw InjectorError("Uitpakken van de pack mislukt.") }
    }
}
