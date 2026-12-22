import Foundation

/// CHANGELOG.md in Keep a Changelog form: `## [0.8.0] - 2026-12-22` headings with `### Added` and
/// bullets under them. The release workflow uses one version's block as the release notes.
public enum Changelog {
    /// The block under `## [version]` up to the next `## ` heading, without the heading and without
    /// blank lines at either end. Nil when the version is missing or has nothing but subheadings.
    public static func section(version: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        let heading = "## [\(version)]"
        guard let start = lines.firstIndex(where: { $0 == heading || $0.hasPrefix(heading + " ") }) else { return nil }
        var block: [String] = []
        for line in lines[(start + 1)...] {
            if line.hasPrefix("## ") { break }
            block.append(line)
        }
        while block.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { block.removeFirst() }
        while block.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { block.removeLast() }
        let hasContent = block.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
        return hasContent ? block.joined(separator: "\n") : nil
    }
}
