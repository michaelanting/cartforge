import Foundation

/// Describes a Virtual Console title without copying any of it: file names and sizes, `config.ini`
/// sections and keys, the first bytes of the game file (its header), and the save size. Meant for
/// supporting more VC systems: each system's emulator lays out its title differently, and this
/// shows how without needing the console.
public enum DonorInspector {
    public static func report(_ url: URL) throws -> String {
        let parts = try Ncch.parseTitle(url)
        var lines: [String] = []
        lines.append("Title ID: \(String(format: "%016llX", parts.titleId))")
        lines.append("Product code: \(parts.productCode)")
        if parts.exheader.count >= 0x1C8 {
            let name = String(decoding: parts.exheader.prefix(8).filter { $0 != 0 }, as: UTF8.self)
            lines.append("Exheader name: \(name)")
            lines.append("Save data size: \(parts.exheader.u64(0x1C0)) bytes")
        }
        lines.append("")
        lines.append("ExeFS:")
        for (name, data) in parts.exefsFiles.sorted(by: { $0.key < $1.key }) {
            lines.append("  \(name)  \(data.count) bytes  sha256 \(data.sha256.hex.prefix(16))…")
        }
        guard !parts.romFs.isEmpty else {
            lines.append("")
            lines.append("No RomFS.")
            return lines.joined(separator: "\n")
        }
        let files = try RomFs.read(parts.romFs)
        lines.append("")
        lines.append("RomFS (\(files.count) files):")
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            var line = "  \(path)  \(data.count) bytes"
            // The game file's header says which format the emulator expects (iNES, SMC, …).
            if path.hasPrefix("/rom/") {
                line += "  header " + data.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ")
            }
            lines.append(line)
        }
        if let config = files["/config.ini"] {
            lines.append("")
            lines.append("config.ini:")
            lines += configSummary(config).map { "  " + $0 }
        }
        return lines.joined(separator: "\n")
    }

    /// Sections with their keys (no values beyond simple numbers, which say what is switched on).
    static func configSummary(_ config: [UInt8]) -> [String] {
        let text = String(decoding: config.map { $0 < 0x80 ? $0 : UInt8(ascii: "?") }, as: UTF8.self)
        var result: [String] = []
        var section = ""
        var keys: [String] = []
        func flush() {
            if !section.isEmpty || !keys.isEmpty { result.append("[\(section)] " + keys.joined(separator: ", ")) }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
                flush()
                section = String(line[line.index(after: line.startIndex)..<end])
                keys = []
            } else if let equals = line.firstIndex(of: "="), !line.hasPrefix(";"), !line.hasPrefix("#") {
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                keys.append(value.count <= 4 && value.allSatisfy { $0.isNumber || $0 == "-" } ? "\(key)=\(value)" : key)
            }
        }
        flush()
        return result
    }
}
