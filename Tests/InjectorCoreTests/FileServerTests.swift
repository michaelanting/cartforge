import Foundation
import Testing
@testable import InjectorCore

/// The HTTP server FBI downloads from, over loopback: a real 3DS is not needed for these checks.
struct FileServerTests {
    @Test func servesFilesOnlyUnderTheirTokenPath() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString) game.cia")
        let content = Data((0..<5000).map { UInt8($0 & 0xFF) })
        try content.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try FileServer(files: [file])
        let port = try await server.start()
        defer { server.stop() }
        let path = try #require(server.paths.first)
        #expect(path.split(separator: "/").first?.count == 12)  // the random token

        let base = "http://127.0.0.1:\(port)/"
        let (whole, response) = try await URLSession.shared.data(from: URL(string: base + path)!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(whole == content)

        var request = URLRequest(url: URL(string: base + path)!)
        request.setValue("bytes=-100", forHTTPHeaderField: "Range")
        let (tail, partial) = try await URLSession.shared.data(for: request)
        #expect((partial as? HTTPURLResponse)?.statusCode == 206)
        #expect(tail == content.suffix(100))

        // Without the token: not found.
        let guess = path.split(separator: "/").dropFirst().joined(separator: "/")
        let (_, missing) = try await URLSession.shared.data(from: URL(string: base + guess)!)
        #expect((missing as? HTTPURLResponse)?.statusCode == 404)
    }
}
