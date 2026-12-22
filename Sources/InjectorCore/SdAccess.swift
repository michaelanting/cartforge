import Foundation

/// Files on the 3DS's SD card: over ftpd, or on the card itself when it is mounted on the Mac.
/// Paths are SD paths starting with "/", e.g. "/cias/game.cia".
public protocol SdAccess: Sendable {
    var label: String { get }
    func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void,
             progress: (@Sendable (Double) -> Void)?) async throws
    func list(_ folder: String) async throws -> [String]
    func get(_ sdPath: String) async throws -> [UInt8]
}

extension SdAccess {
    public func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void) async throws {
        try await put(local, at: sdPath, log: log, progress: nil)
    }

    public func put(_ data: [UInt8], at sdPath: String, log: @escaping @Sendable (String) -> Void) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try writeFile(data, to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        try await put(temp, at: sdPath, log: log)
    }
}

/// The SD card mounted on the Mac (a card reader), identified by its root folder.
public struct SdCardAccess: SdAccess {
    public let root: URL
    public init(root: URL) { self.root = root }
    public var label: String { String(localized: "SD-kaart \(root.lastPathComponent)") }

    private func url(_ sdPath: String) -> URL { root.appendingPathComponent(String(sdPath.drop { $0 == "/" })) }

    public func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void,
                    progress: (@Sendable (Double) -> Void)?) async throws {
        let fm = FileManager.default
        // Only a file inside the card: a folder at the target would be deleted with all it holds.
        guard !sdPath.hasSuffix("/"), !sdPath.split(separator: "/").contains(".."),
              !sdPath.split(separator: "/").isEmpty else {
            throw InjectorError("Geen geldig bestandspad op de SD-kaart: \(sdPath)")
        }
        let target = url(sdPath)
        var isFolder: ObjCBool = false
        if fm.fileExists(atPath: target.path, isDirectory: &isFolder), isFolder.boolValue {
            throw InjectorError("Op de SD-kaart is \(sdPath) een map, geen bestand. Er is niets overschreven.")
        }
        log(String(localized: "Kopiëren naar \(label): \(sdPath)…"))
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copy next to the target and swap at the end, so a broken-off copy keeps the old file.
        let partial = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).part")
        try? fm.removeItem(at: partial)
        do {
            // In blocks of 4 MB, so large DS ROMs show progress.
            let size = (try? fm.attributesOfItem(atPath: local.path)[.size] as? Int) ?? 0
            fm.createFile(atPath: partial.path, contents: nil)
            let input = try FileHandle(forReadingFrom: local), output = try FileHandle(forWritingTo: partial)
            defer { try? input.close(); try? output.close() }
            var done = 0
            while let chunk = try input.read(upToCount: 4 << 20), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
                done += chunk.count
                if size > 0 { progress?(Double(done) / Double(size)) }
                await Task.yield()
            }
            try output.synchronize()
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: partial, to: target)
        log(String(localized: "Gekopieerd: \(sdPath)"))
    }

    public func list(_ folder: String) async throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url(folder).path).filter { !$0.hasPrefix(".") }
    }

    public func get(_ sdPath: String) async throws -> [UInt8] { try readFile(url(sdPath)) }

    /// Mounted volumes that look like a 3DS SD card (they have a "Nintendo 3DS" folder).
    public static func detect() -> [URL] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                            options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Nintendo 3DS").path) }
    }
}

/// ftpd on the 3DS, through the system's curl.
public struct FtpAccess: SdAccess {
    public let target: FtpUpload.Target
    public init(target: FtpUpload.Target) { self.target = target }
    public var label: String { "3DS (\(target.host))" }

    public func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void,
                    progress: (@Sendable (Double) -> Void)?) async throws {
        try await FtpUpload.upload(local, to: sdPath, target: target, log: log, progress: progress)
    }

    public func list(_ folder: String) async throws -> [String] {
        let path = folder.hasSuffix("/") ? folder : folder + "/"
        let output = try await curl(["--list-only", url(path)])
        // ftpd answers NLST with full paths ("/Nintendo 3DS/abc…"); keep only the names.
        return String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .map { $0.split(separator: "/").last.map(String.init) ?? $0 }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public func get(_ sdPath: String) async throws -> [UInt8] { try await curl([url(sdPath)]) }

    private func url(_ sdPath: String) -> String {
        let encoded = sdPath.split(separator: "/", omittingEmptySubsequences: false).map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? String($0)
        }.joined(separator: "/")
        return "ftp://\(target.host):\(target.port)\(encoded.hasPrefix("/") ? encoded : "/" + encoded)"
    }

    private func curl(_ arguments: [String]) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["--silent", "--show-error", "--connect-timeout", "8", "--speed-limit", "1", "--speed-time", "30",
                                 "--user", "anonymous:"] + arguments
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            let collected = DataBox()
            output.fileHandleForReading.readabilityHandler = { collected.append($0.availableData) }
            process.terminationHandler = { process in
                output.fileHandleForReading.readabilityHandler = nil
                collected.append(output.fileHandleForReading.readDataToEndOfFile())
                let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if process.terminationStatus == 0 {
                    continuation.resume(returning: collected.bytes)
                } else if process.terminationStatus == 78 || process.terminationStatus == 9 {
                    continuation.resume(throwing: InjectorError("Niet gevonden op de 3DS."))
                } else {
                    continuation.resume(throwing: InjectorError(
                        "FTP mislukt (curl \(process.terminationStatus)): \(message.trimmingCharacters(in: .whitespacesAndNewlines))"))
                }
            }
            do { try process.run() } catch {
                continuation.resume(throwing: InjectorError("Kan curl niet starten: \(error.localizedDescription)"))
            }
        }
    }
}

private final class DataBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
    var bytes: [UInt8] { lock.lock(); defer { lock.unlock() }; return Array(data) }
}
