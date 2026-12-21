import Foundation
import Network

/// Installs CIAs with FBI's "Remote Install → Receive URLs over the network": the Mac serves the
/// files over HTTP and sends their URLs to the 3DS on port 5000, like FBI's servefiles.py:
/// a big-endian u32 length, then the URLs separated by newlines. FBI answers with one byte when
/// it is done.
public enum FbiInstall {
    public static func install(_ files: [URL], host: String, port: UInt16 = 5000,
                               log: @escaping @Sendable (String) -> Void) async throws {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { throw InjectorError("Vul het IP-adres van je 3DS in bij Instellingen → 3DS-verbinding.") }
        guard let localIp = LocalAddress.ipv4(reaching: host) else {
            throw InjectorError("Geen netwerkverbinding gevonden in hetzelfde netwerk als \(host).")
        }
        let server = try FileServer(files: files)
        let httpPort = try await server.start()
        defer { server.stop() }
        let urls = server.paths.map { "http://\(localIp):\(httpPort)/\($0)" }
        log(String(localized: "Bestanden aangeboden op \(localIp):\(httpPort); FBI op \(host) krijgt de links…"))
        let payload = Array(urls.joined(separator: "\n").utf8)
        var message = [UInt8](repeating: 0, count: 4)
        let length = UInt32(payload.count)
        for i in 0..<4 { message[i] = UInt8(truncatingIfNeeded: length >> (8 * (3 - i))) }
        message += payload
        log(String(localized: "Naar FBI: lengte \(payload.count) (\(message.prefix(4).map { String(format: "%02X", $0) }.joined(separator: " "))), \(urls.joined(separator: " "))"))
        try await sendAndWait(message, host: host, port: port, log: log)
        log(String(localized: "FBI is klaar met installeren."))
    }

    /// Sends the URL list, then waits for FBI's one-byte answer (it comes after the installs).
    private static func sendAndWait(_ message: [UInt8], host: String, port: UInt16,
                                    log: @escaping @Sendable (String) -> Void) async throws {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { connection.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                if ProcessInfo.processInfo.environment["CARTFORGE_DEBUG"] != nil { log("debug: \(state)") }
                switch state {
                case .ready:
                    connection.send(content: Data(message), completion: .contentProcessed { error in
                        if let error {
                            once.run { continuation.resume(throwing: error) }
                            return
                        }
                        log(String(localized: "Links verstuurd. Bevestig de installatie op je 3DS als FBI daarom vraagt."))
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, error in
                            once.run {
                                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                            }
                        }
                    })
                case .failed(let error), .waiting(let error):
                    once.run {
                        continuation.resume(throwing: InjectorError(
                            "Kan FBI op \(host) niet bereiken (\(error.localizedDescription)). Open op je 3DS FBI → Remote Install → Receive URLs over the network."))
                    }
                default:
                    break
                }
            }
            connection.start(queue: .global())
        }
    }
}

private final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

/// Serves files for FBI's "Scan QR Code": the QR holds the URLs, so nothing goes to port 5000.
public final class FbiQrSession: @unchecked Sendable {
    private let server: FileServer
    public private(set) var urls: [String] = []

    public init(files: [URL]) throws { server = try FileServer(files: files) }

    /// Starts serving; returns the text for the QR code (URLs separated by newlines).
    public func start(reaching host: String) async throws -> String {
        guard let localIp = LocalAddress.ipv4(reaching: host.isEmpty ? "192.168.1.1" : host) else {
            throw InjectorError("Geen netwerkverbinding gevonden.")
        }
        let port = try await server.start()
        urls = server.paths.map { "http://\(localIp):\(port)/\($0)" }
        return urls.joined(separator: "\n")
    }

    public func stop() { server.stop() }
}

/// A tiny HTTP server for a fixed set of files: GET and HEAD, with Range support.
final class FileServer: @unchecked Sendable {
    let files: [String: URL]
    let paths: [String]
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "cartforge.fileserver")

    init(files: [URL]) throws {
        var map: [String: URL] = [:]
        var paths: [String] = []
        for (index, file) in files.enumerated() {
            let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/", "&", "?", "#"]))
                ?? "file\(index).cia"
            let path = "\(index)/\(name)"
            map[path] = file
            paths.append(path)
        }
        self.files = map
        self.paths = paths
    }

    func start() async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener?.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        readRequest(connection, buffer: Data())
    }

    private func readRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if done || buffer.count > 65536 { connection.cancel() } else { self.readRequest(connection, buffer: buffer) }
                return
            }
            self.respond(connection, header: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
        }
    }

    private func respond(_ connection: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { connection.cancel(); return }
        let method = String(parts[0])
        let path = String(parts[1].drop(while: { $0 == "/" }))
        guard let url = files[path] ?? files[path.removingPercentEncoding ?? ""],
              let handle = try? FileHandle(forReadingFrom: url),
              let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int else {
            send(connection, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", then: nil)
            return
        }
        var start = 0, end = size - 1, status = "200 OK"
        if let range = lines.first(where: { $0.lowercased().hasPrefix("range:") }),
           let spec = range.split(separator: "=").last {
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            if let lower = Int(bounds.first ?? "") { start = lower }
            if bounds.count > 1, let upper = Int(bounds[1]) { end = min(upper, size - 1) }
            status = "206 Partial Content"
        }
        var response = "HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(end - start + 1)\r\n"
        if status.hasPrefix("206") { response += "Content-Range: bytes \(start)-\(end)/\(size)\r\n" }
        response += "Accept-Ranges: bytes\r\nConnection: close\r\n\r\n"
        try? handle.seek(toOffset: UInt64(start))
        send(connection, response) { [weak self] in
            if method == "HEAD" { connection.cancel(); try? handle.close(); return }
            self?.stream(connection, handle: handle, remaining: end - start + 1)
        }
    }

    private func send(_ connection: NWConnection, _ text: String, then next: (() -> Void)?) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
            if error != nil || next == nil { connection.cancel(); return }
            next?()
        })
    }

    private func stream(_ connection: NWConnection, handle: FileHandle, remaining: Int) {
        guard remaining > 0, let chunk = try? handle.read(upToCount: min(remaining, 256 * 1024)), !chunk.isEmpty else {
            try? handle.close()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil else { try? handle.close(); connection.cancel(); return }
            self?.stream(connection, handle: handle, remaining: remaining - chunk.count)
        })
    }
}

/// The Mac's IPv4 address on the network of a given host (same /24 preferred).
enum LocalAddress {
    static func ipv4(reaching host: String) -> String? {
        var addresses: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = pointer {
            defer { pointer = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0, entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                addresses.append(String(cString: buffer))
            }
        }
        let prefix = host.split(separator: ".").prefix(3).joined(separator: ".") + "."
        return addresses.first { $0.hasPrefix(prefix) } ?? addresses.first
    }
}
