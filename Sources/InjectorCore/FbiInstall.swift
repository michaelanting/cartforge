import Foundation
import Network

/// Installs CIAs with FBI's "Remote Install → Receive URLs over the network": the Mac serves the
/// files over HTTP and sends their URLs to the 3DS on port 5000, like FBI's servefiles.py:
/// a big-endian u32 length, then the URLs separated by newlines. FBI answers with one byte when
/// it is done.
public enum FbiInstall {
    /// `progress` follows what FBI fetches from the Mac (0...1). Cancelling the task stops the
    /// install: the server and the connection to FBI close, and FBI shows an error on the 3DS.
    public static func install(_ files: [URL], host: String, port: UInt16 = 5000,
                               log: @escaping @Sendable (String) -> Void,
                               progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { throw InjectorError("Vul het IP-adres van je 3DS in bij Instellingen → 3DS-verbinding.") }
        guard let localIp = LocalAddress.ipv4(reaching: host) else {
            throw InjectorError("Geen netwerkverbinding gevonden in hetzelfde netwerk als \(host).")
        }
        let server = try FileServer(files: files)
        let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        if let progress, total > 0 {
            // Range requests can fetch a part twice, so this is an estimate: capped at 100%.
            server.onSent = { sent in progress(min(1, Double(sent) / Double(total))) }
        }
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
        do {
            try await sendAndWait(message, host: host, port: port, log: log)
        } catch where Task.isCancelled || error is CancellationError {
            throw InjectorError("Installatie gestopt. Druk op je 3DS in FBI op B, of op A bij een foutmelding.")
        }
        log(String(localized: "FBI is klaar met installeren."))
    }

    /// Sends the URL list, then waits for FBI's one-byte answer (it comes after the installs).
    private static func sendAndWait(_ message: [UInt8], host: String, port: UInt16,
                                    log: @escaping @Sendable (String) -> Void) async throws {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { connection.cancel() }
        try await withTaskCancellationHandler {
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
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { content, _, _, error in
                            once.run {
                                // Only FBI's byte means done; a closed connection without it is not.
                                if let content, !content.isEmpty {
                                    continuation.resume()
                                } else if let error {
                                    continuation.resume(throwing: error)
                                } else {
                                    continuation.resume(throwing: InjectorError(
                                        "FBI sloot de verbinding zonder te bevestigen. Kijk op je 3DS of de installatie gelukt is."))
                                }
                            }
                        }
                    })
                case .failed(let error), .waiting(let error):
                    once.run {
                        continuation.resume(throwing: InjectorError(
                            "Kan FBI op \(host) niet bereiken (\(error.localizedDescription)). Open op je 3DS FBI → Remote Install → Receive URLs over the network."))
                    }
                case .cancelled:
                    once.run { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            connection.start(queue: .global())
        }
        } onCancel: {
            connection.cancel()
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
    /// Open connections, touched only on `queue`; closed on `stop()`.
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// The 3DS fetches one file at a time; more than this is not FBI.
    private static let maxConnections = 8
    /// Total bytes sent so far, reported after every block (set before `start`).
    var onSent: (@Sendable (Int) -> Void)?
    private var sentTotal = 0

    init(files: [URL]) throws {
        var map: [String: URL] = [:]
        var paths: [String] = []
        // The server answers anyone on the network while it runs: a random part in every path means
        // only the device that got the links (FBI) can ask for the files.
        let token = (0..<6).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        for (index, file) in files.enumerated() {
            let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/", "&", "?", "#"]))
                ?? "file\(index).cia"
            let path = "\(token)/\(index)/\(name)"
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

    func stop() {
        listener?.cancel()
        queue.async { [self] in
            for connection in connections.values { connection.cancel() }
            connections.removeAll()
        }
    }

    private func serve(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard connections.count < Self.maxConnections else { connection.cancel(); return }
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.connections[id] = nil
                self?.headerRead.remove(id)
            default: break
            }
        }
        connection.start(queue: queue)
        // A client that never finishes its request (or a slow one on purpose) is dropped.
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            if self?.headerRead.contains(id) == false { connection.cancel() }
        }
        readRequest(connection, buffer: Data())
    }

    /// Connections whose request header arrived, so the header timeout leaves them alone.
    private var headerRead: Set<ObjectIdentifier> = []

    private func readRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if done || buffer.count > 65536 { connection.cancel() } else { self.readRequest(connection, buffer: buffer) }
                return
            }
            self.headerRead.insert(ObjectIdentifier(connection))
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
        if let header = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
            guard let range = HttpRange.parse(String(header.dropFirst("range:".count)), size: size) else {
                send(connection, "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", then: nil)
                try? handle.close()
                return
            }
            start = range.lowerBound
            end = range.upperBound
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
            if let self {
                self.sentTotal += chunk.count
                self.onSent?(self.sentTotal)
            }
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

/// The byte range of an HTTP `Range` header ("bytes=0-499", "bytes=500-", "bytes=-500").
public enum HttpRange {
    /// The bytes to send of a file of `size` bytes; nil when the range cannot be satisfied.
    public static func parse(_ header: String, size: Int) -> ClosedRange<Int>? {
        let value = header.trimmingCharacters(in: .whitespaces)
        guard size > 0, value.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = value.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
        let bounds = spec.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        let lower = Int(bounds[0]), upper = Int(bounds[1])
        switch (lower, upper) {
        case let (start?, end?):
            guard start <= end, start < size else { return nil }
            return start...min(end, size - 1)
        case let (start?, nil) where bounds[1].isEmpty:
            guard start < size else { return nil }
            return start...(size - 1)
        case let (nil, length?) where bounds[0].isEmpty:
            // The last `length` bytes.
            guard length > 0 else { return nil }
            return max(0, size - length)...(size - 1)
        default:
            return nil
        }
    }
}
