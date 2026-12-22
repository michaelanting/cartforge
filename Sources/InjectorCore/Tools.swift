import Foundation

/// The bundled command-line tools (makerom, bannertool) and NDS forwarder files.
public enum Tools {
    /// Folder with makerom, bannertool and the nds/ files: the app bundle's Resources/tools, the
    /// CARTFORGE_TOOLS (or the older NSUI_TOOLS) environment variable, or Vendor/tools next to the
    /// package during development.
    public static func directory() throws -> URL {
        let fm = FileManager.default
        var candidates: [URL] = []
        let environment = ProcessInfo.processInfo.environment
        if let env = environment["CARTFORGE_TOOLS"] ?? environment["NSUI_TOOLS"] {
            candidates.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("tools", isDirectory: true))
        }
        #if DEBUG
        // During development only: a release build never runs tools from whatever folder it is started in.
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Vendor/tools"))
        #endif
        // .build/<config>/executable → package root.
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var folder = executable.deletingLastPathComponent()
        for _ in 0..<4 {
            candidates.append(folder.appendingPathComponent("Vendor/tools"))
            folder = folder.deletingLastPathComponent()
        }
        for candidate in candidates where fm.isExecutableFile(atPath: candidate.appendingPathComponent("makerom").path) {
            return candidate
        }
        throw InjectorError("makerom en bannertool niet gevonden. Draai scripts/fetch-tools.sh of zet CARTFORGE_TOOLS.")
    }

    /// Runs a tool from the tools folder in `workingDirectory`; throws with its output on failure.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String], in workingDirectory: URL) async throws -> String {
        let executable = try directory().appendingPathComponent(tool)
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = workingDirectory
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            // Read while the tool runs, so a full pipe never blocks it.
            let collector = OutputCollector()
            pipe.fileHandleForReading.readabilityHandler = { handle in collector.append(handle.availableData) }
            process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
                let output = collector.text
                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    let tail = output.split(separator: "\n").suffix(8).joined(separator: "\n")
                    continuation.resume(throwing: InjectorError(
                        "\(tool) faalde (code \(process.terminationStatus)):\n\(tail)"))
                }
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: InjectorError("Kan \(tool) niet starten: \(error.localizedDescription)"))
            }
        }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
