import Foundation
import Network
import Testing
@testable import InjectorCore

/// Stop must really stop: tools end, and an FBI install that waits for the 3DS gives up.
struct CancelTests {
    @Test func processOutputAndStatus() async throws {
        let result = try await ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo hi; echo oops >&2; exit 3"],
                                                 mergeErrors: true)
        #expect(result.status == 3)
        let text = String(decoding: result.output, as: UTF8.self)
        #expect(text.contains("hi") && text.contains("oops"))
    }

    @Test func cancellingStopsTheProcess() async throws {
        let task = Task { try await ProcessRunner.run(URL(fileURLWithPath: "/bin/sleep"), ["30"]) }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func cancellingAnFbiInstallStopsWaiting() async throws {
        // A stand-in for FBI: takes the URL list and never answers.
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in }
        }
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state { continuation.yield(listener.port?.rawValue ?? 0); continuation.finish() }
            }
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        var port: UInt16 = 0
        for await value in ready { port = value }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).cia")
        try Data(repeating: 1, count: 1024).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let task = Task { try await FbiInstall.install([file], host: "127.0.0.1", port: port, log: { _ in }) }
        try await Task.sleep(for: .milliseconds(500))
        task.cancel()
        let start = ContinuousClock.now
        await #expect(throws: InjectorError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(3))
    }
}
