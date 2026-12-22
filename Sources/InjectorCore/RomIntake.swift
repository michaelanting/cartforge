import Foundation

/// What adding a ROM needs from the file: its header and its content key. Reading the key can mean
/// reading the whole ROM (up to 512 MB), so the app calls this off the main actor.
public struct PreparedRom: Sendable {
    public let info: RomInfo
    public let key: String
}

public enum RomIntake {
    public static func prepare(_ url: URL) throws -> PreparedRom {
        let info = try RomInfo.read(url)
        return PreparedRom(info: info, key: IdRegistry.key(for: info))
    }

    /// The ROM files among `urls`, with folders searched recursively, each folder sorted by name.
    public static func romFiles(in urls: [URL]) -> [URL] {
        var files: [URL] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                let found = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles, .skipsPackageDescendants])?
                    .compactMap { $0 as? URL }
                    .filter { GameSystem.from(fileExtension: $0.pathExtension) != nil } ?? []
                files += found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else {
                files.append(url)
            }
        }
        return files
    }
}
