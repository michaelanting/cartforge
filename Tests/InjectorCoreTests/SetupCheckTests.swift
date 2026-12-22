import Foundation
import Testing
@testable import InjectorCore

/// An SD card in memory: folder → names, or an error for every call.
private struct FakeCard: SdAccess {
    var folders: [String: [String]] = [:]
    var unreachable = false
    var label: String { "fake" }
    func put(_ local: URL, at sdPath: String, log: @escaping @Sendable (String) -> Void,
             progress: (@Sendable (Double) -> Void)?) async throws {}
    func list(_ folder: String) async throws -> [String] {
        if unreachable { throw InjectorError("unreachable") }
        guard let names = folders[folder] else { throw InjectorError("no such folder") }
        return names
    }
    func get(_ sdPath: String) async throws -> [UInt8] { [] }
}

struct SetupCheckTests {
    @Test func forwarderPackStates() async {
        let installed = FakeCard(folders: ["/": ["_nds", "3ds"], "/_nds": ["nds-bootstrap-release.nds", "ntr-forwarder"]])
        #expect(await SetupCheck.forwarderPack(on: installed) == .done)
        let missing = FakeCard(folders: ["/": ["3ds", "Nintendo 3DS"]])
        #expect(await SetupCheck.forwarderPack(on: missing) == .needed)
        let empty = FakeCard(folders: ["/": ["_nds"], "/_nds": ["TWiLight Menu.ini"]])
        #expect(await SetupCheck.forwarderPack(on: empty) == .needed)
        // No card or 3DS reachable: unknown, never "needed".
        #expect(await SetupCheck.forwarderPack(on: FakeCard(unreachable: true)) == .unknown)
    }
}
