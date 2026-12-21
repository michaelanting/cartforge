import SwiftUI

/// One log line with an icon, a color per kind and highlighted paths, URLs and hex values.
struct LogLineView: View {
    let line: String

    enum Kind {
        case error, warning, success, step, detail

        /// Recognizes log lines by their wording, in Dutch and in English (the app's localizations).
        init(_ line: String) {
            let lower = line.lowercased()
            if lower.hasPrefix("fout") || lower.contains("mislukt") || lower.hasPrefix("error") || lower.contains("failed") {
                self = .error
            } else if lower.hasPrefix("let op") || lower.hasPrefix("waarschuwing") || lower.contains("niet gevonden")
                        || lower.contains("overgeslagen") || lower.hasPrefix("note:") || lower.hasPrefix("warning")
                        || lower.contains("not found") || lower.contains("skipped") {
                self = .warning
            } else if ["klaar", "geüpload", "gekopieerd", "gelukt", "herkend", "fbi is klaar", "box art gevonden",
                       "checkpoint-map", "done", "uploaded", "copied", "succeeded", "fbi has finished",
                       "checkpoint folder"].contains(where: lower.hasPrefix) {
                self = .success
            } else if line.hasSuffix("…") {
                self = .step
            } else {
                self = .detail
            }
        }

        var symbol: String {
            switch self {
            case .error: "xmark.octagon.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .success: "checkmark.circle.fill"
            case .step: "arrow.right.circle"
            case .detail: "circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .error: .red
            case .warning: .orange
            case .success: .green
            case .step: .accentColor
            case .detail: .secondary
            }
        }
    }

    var body: some View {
        let kind = Kind(line)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind.symbol)
                .font(kind == .detail ? .system(size: 4) : .caption)
                .foregroundStyle(kind.color)
                .frame(width: 14)
            Text(Self.highlighted(line, kind: kind))
                .font(.callout)
                .foregroundStyle(kind == .detail ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Paths, URLs, hex values and file names in monospaced accent; the rest stays plain.
    static func highlighted(_ line: String, kind: Kind) -> AttributedString {
        var text = AttributedString(line)
        if kind == .error { text.foregroundColor = .red }
        let patterns = [
            #"https?://\S+"#,                                   // URLs
            #"(?:sd:)?/[^\s,;()]+"#,                            // SD and Mac paths
            #"\b0x[0-9A-Fa-f]+\b|\b[0-9A-F]{16}\b|\b(?:[0-9A-F]{2} ){3}[0-9A-F]{2}\b"#,  // hex, title IDs, bytes
            #"\b[\w .()'-]+\.(?:cia|nds|gba|gbc|gb|sav|png|wav|ips)\b"#,  // file names
            #"\b\d+(?:[.,]\d+)? (?:bytes|KB|MB|GB)\b"#,           // sizes
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = line as NSString
            for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                guard let range = Range(match.range, in: line),
                      let lower = AttributedString.Index(range.lowerBound, within: text),
                      let upper = AttributedString.Index(range.upperBound, within: text) else { continue }
                text[lower..<upper].font = .callout.monospaced()
                text[lower..<upper].foregroundColor = kind == .error ? .red : .accentColor
            }
        }
        return text
    }
}
