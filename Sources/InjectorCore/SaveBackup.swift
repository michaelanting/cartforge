import Foundation

/// "Back up all saves": every game's save under its own name in one zip.
public enum SaveBackup {
    /// `fileName`, or with the unique ID added when another game already has that name in the backup:
    /// a GBC and a GBA ROM may both be called "Frogger (USA)". Names that differ only in case or in how
    /// an accent is written are the same file on the Mac.
    public static func uniqueName(_ fileName: String, uniqueId: UInt32, taken: inout Set<String>) -> String {
        func claim(_ name: String) -> Bool {
            taken.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted
        }
        if claim(fileName) { return fileName }
        let base = (fileName as NSString).deletingPathExtension, ext = (fileName as NSString).pathExtension
        let suffix = String(format: " [%05X]", uniqueId)
        var name = base + suffix + "." + ext
        var count = 2
        while !claim(name) {
            name = "\(base)\(suffix) \(count).\(ext)"
            count += 1
        }
        return name
    }

    /// Packs the files in `folder` as a zip at `target`.
    public static func zip(_ folder: URL, to target: URL) async throws {
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"),
                                                 ["-c", "-k", "--norsrc", folder.path, target.path])
        guard result.status == 0 else { throw InjectorError("ditto \(result.status)") }
    }
}
