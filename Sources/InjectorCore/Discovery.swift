import Foundation
import Network

/// Finds a 3DS running ftpd on the local network: every address of the Mac's /24 is tried on port
/// 5000, and ftpd answers a connection with "220". Silent listeners (FBI, AirPlay) are left alone:
/// sending them anything could disturb FBI.
public enum Discovery {
    public struct Found: Sendable, Hashable {
        public let host: String
        public let greeting: String
    }

    public static func findFtpd(port: UInt16 = 5000) async -> [Found] {
        guard let own = LocalAddress.ipv4(reaching: "192.168.1.1") else { return [] }
        let parts = own.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let prefix = parts.prefix(3).joined(separator: ".")
        let hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != own }
        return await withTaskGroup(of: Found?.self) { group in
            var results: [Found] = []
            var next = 0
            // At most 48 connections at a time.
            func add() {
                guard next < hosts.count else { return }
                let host = hosts[next]
                next += 1
                group.addTask { await probe(host, port: port) }
            }
            for _ in 0..<48 { add() }
            while let result = await group.next() {
                if let result { results.append(result) }
                add()
            }
            return results.sorted { $0.host.localizedStandardCompare($1.host) == .orderedAscending }
        }
    }

    /// Connects and waits up to 1.5 s for an FTP greeting; sends nothing.
    static func probe(_ host: String, port: UInt16) async -> Found? {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { connection.cancel() }
        return await withCheckedContinuation { continuation in
            let once = OnceFlag()
            let queue = DispatchQueue(label: "cartforge.discovery.\(host)")
            queue.asyncAfter(deadline: .now() + 1.5) { once.run { continuation.resume(returning: nil) } }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.receive(minimumIncompleteLength: 3, maximumLength: 256) { data, _, _, _ in
                        let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                        once.run {
                            continuation.resume(returning: text.hasPrefix("220")
                                ? Found(host: host, greeting: text.trimmingCharacters(in: .whitespacesAndNewlines)) : nil)
                        }
                    }
                case .failed, .waiting, .cancelled:
                    once.run { continuation.resume(returning: nil) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }
}

private final class OnceFlag: @unchecked Sendable {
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
