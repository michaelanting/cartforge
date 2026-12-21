import Foundation

/// Uploads to a 3DS running ftpd (or any FTP server) with the system's curl.
public enum FtpUpload {
    public struct Target: Sendable, Equatable {
        public var host: String
        public var port: Int

        public init(host: String, port: Int = 5000) {
            self.host = host
            self.port = port
        }
    }

    /// Uploads `file` to `remotePath` (e.g. "/cias/game.cia"), creating folders as needed.
    public static func upload(_ file: URL, to remotePath: String, target: Target,
                              log: @escaping @Sendable (String) -> Void) async throws {
        let host = target.host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" })
        else { throw InjectorError("Ongeldig 3DS-adres: \(target.host)") }
        let path = remotePath.hasPrefix("/") ? remotePath : "/" + remotePath
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false).map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? String($0)
        }.joined(separator: "/")
        let url = "ftp://\(host):\(target.port)\(encoded)"
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        log("Uploaden naar \(host): \(path) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))…")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["--silent", "--show-error", "--ftp-create-dirs", "--connect-timeout", "8",
                                 "--user", "anonymous:", "-T", file.path, url]
            let pipe = Pipe()
            process.standardError = pipe
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { process in
                let error = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let hint = process.terminationStatus == 7 || process.terminationStatus == 28
                        ? " Draait ftpd op je 3DS en klopt het IP-adres?" : ""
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
        log("Geüpload: \(path)")
    }

    /// The FTP path of an SD path: "sd:/roms/nds/x.nds" becomes "/roms/nds/x.nds".
    public static func remotePath(forSdPath sdPath: String) -> String {
        var path = sdPath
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
