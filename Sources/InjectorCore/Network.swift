import Foundation

/// Uploads to a 3DS running ftpd (or any FTP server) with the system's curl.
public enum FtpUpload {
    public struct Target: Sendable, Equatable {
        public var host: String
        public var port: Int

        /// The host is trimmed: a pasted address often ends in a space, which breaks the FTP URL.
        public init(host: String, port: Int = 5000) {
            self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            self.port = port
        }
    }

    /// Uploads `file` to `remotePath` (e.g. "/cias/game.cia"), creating folders as needed.
    public static func upload(_ file: URL, to remotePath: String, target: Target,
                              log: @escaping @Sendable (String) -> Void,
                              progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let host = target.host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" })
        else { throw InjectorError("Ongeldig 3DS-adres: \(target.host)") }
        let path = remotePath.hasPrefix("/") ? remotePath : "/" + remotePath
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false).map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? String($0)
        }.joined(separator: "/")
        let url = "ftp://\(host):\(target.port)\(encoded)"
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        log(String(localized: "Uploaden naar \(host): \(path) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))…"))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            // --progress-bar writes "###   42.0%" updates to stderr; errors still come with --show-error.
            // Stop when nothing moves for 30 seconds (3DS asleep, Wi-Fi gone) instead of hanging forever.
            process.arguments = ["--progress-bar", "--show-error", "--ftp-create-dirs", "--connect-timeout", "8",
                                 "--speed-limit", "1", "--speed-time", "30",
                                 "--user", "anonymous:", "-T", file.path, url]
            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = FileHandle.nullDevice
            let stderr = ProgressParser(report: progress)
            pipe.fileHandleForReading.readabilityHandler = { stderr.feed($0.availableData) }
            process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                stderr.feed(pipe.fileHandleForReading.readDataToEndOfFile())
                let error = stderr.errorText
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let hint = process.terminationStatus == 7 || process.terminationStatus == 28
                        ? String(localized: " Draait ftpd op je 3DS en klopt het IP-adres?") : ""
                    continuation.resume(throwing: InjectorError(
                        "Upload mislukt (curl \(process.terminationStatus)): \(error.trimmingCharacters(in: .whitespacesAndNewlines))\(hint)"))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: InjectorError("Kan curl niet starten: \(error.localizedDescription)"))
            }
        }
        log(String(localized: "Geüpload: \(path)"))
    }

    /// The FTP path of an SD path: "sd:/roms/nds/x.nds" becomes "/roms/nds/x.nds".
    public static func remotePath(forSdPath sdPath: String) -> String {
        var path = sdPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.lowercased().hasPrefix("sd:") { path.removeFirst(3) }
        return path.hasPrefix("/") ? path : "/" + path
    }
}

extension FtpUpload {
    /// Lists the root folder to see whether ftpd answers.
    public static func check(_ target: Target) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["--silent", "--show-error", "--list-only", "--connect-timeout", "5",
                                 "--user", "anonymous:", "ftp://\(target.host):\(target.port)/"]
            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { process in
                let error = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                continuation.resume(returning: process.terminationStatus == 0
                    ? nil : error.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            do { try process.run() } catch { continuation.resume(returning: error.localizedDescription) }
        }
    }
}

/// Reads curl's --progress-bar output: reports the last percentage and keeps the other text
/// (error messages) for the caller.
final class ProgressParser: @unchecked Sendable {
    private let report: (@Sendable (Double) -> Void)?
    private var text = ""
    private let lock = NSLock()

    init(report: (@Sendable (Double) -> Void)?) { self.report = report }

    func feed(_ data: Data) {
        guard !data.isEmpty else { return }
        let chunk = String(decoding: data, as: UTF8.self)
        lock.lock()
        text += chunk
        lock.unlock()
        let percentages = chunk.matches(of: #/(\d{1,3}(?:[.,]\d)?)%/#).compactMap {
            Double($0.output.1.replacingOccurrences(of: ",", with: "."))
        }
        if let last = percentages.last { report?(min(1, last / 100)) }
    }

    /// Everything but the progress bar: lines without "#" and "%".
    var errorText: String {
        lock.lock()
        defer { lock.unlock() }
        return text.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .filter { !$0.contains("#") && !$0.contains("%") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
    }
}
