import Foundation
import Testing
@testable import CartForge
@testable import InjectorCore

/// The build queue and the saved project list, with fake tools instead of makerom and bannertool.
/// Everything the app stores goes to a temporary folder (see `AppPaths.testSupport`).
@MainActor
@Suite(.serialized)
final class QueueTests {
    private let model = AppModel.shared
    private let folder: URL
    private let tools: URL
    private var queueFile: URL { AppPaths.support.appendingPathComponent("queue.json") }

    init() throws {
        try #require(AppPaths.support != AppPaths.userSupport)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cartforge-app-\(UUID().uuidString)")
        tools = folder.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: tools.appendingPathComponent("nds"), withIntermediateDirectories: true)
        // Writes the file after -o; makerom takes a moment and notes when it starts and ends.
        let script = """
        #!/bin/bash
        here="$(dirname "$0")"
        while [ $# -gt 1 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
        if [ "$(basename "$0")" = makerom ]; then echo start >> "$here/log"; sleep 0.15; echo end >> "$here/log"; fi
        echo built > "$out"
        """
        for name in ["makerom", "bannertool"] {
            let file = tools.appendingPathComponent(name)
            try Data(script.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        for name in ["forwarder.elf", "build-cia.rsf", "dsboot.wav"] {
            try Data([1]).write(to: tools.appendingPathComponent("nds/\(name)"))
        }
        reset()
        model.lookUpOnline = false
        model.afterBuild = .nothing
        model.outputFolder = folder.appendingPathComponent("out")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func reset() {
        model.items = []
        model.selection = nil
        model.alert = nil
        QueueStore.unresolved = []
        try? FileManager.default.removeItem(at: queueFile)
    }

    /// A DS ROM of only a header: no template is needed to build it.
    private func rom(_ name: String) throws -> URL {
        var data = [UInt8](repeating: 0, count: 0x200)
        data.replaceSubrange(0..<4, with: Array("TEST".utf8))
        data.replaceSubrange(0x0C..<0x10, with: Array("ATST".utf8))
        data.replaceSubrange(0x100..<(0x100 + name.utf8.count), with: Array(name.utf8))
        let url = folder.appendingPathComponent(name + ".nds")
        try Data(data).write(to: url)
        return url
    }

    private func item(_ name: String) throws -> GameItem {
        let item = GameItem(rom: try RomInfo.read(try rom(name)), avoiding: Set(model.items.compactMap(\.uniqueId)))
        item.shortTitle = name
        model.items.append(item)
        return item
    }

    private func build(_ items: [GameItem]) { Tools.$testDirectory.withValue(tools) { model.build(items) } }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<1000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("timed out: \(what)")
    }

    private var toolLog: [String] {
        ((try? String(contentsOf: tools.appendingPathComponent("log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func isDone(_ item: GameItem) -> Bool { if case .done = item.status { true } else { false } }

    // MARK: Build queue

    @Test func oneQueueBuildsEachGameOnce() async throws {
        let a = try item("Aaa"), b = try item("Bbb"), c = try item("Ccc")
        build([a, b])
        build([b, c])  // while the first runs: b is waiting already
        #expect(b.status == .queued && c.status == .queued)
        #expect(!b.canBuild)
        // Busy the whole time, also between two games: an update waits for it.
        var idleTooEarly = false
        try await wait("queue") {
            if !model.isBusy && !isDone(c) { idleTooEarly = true }
            return !model.isBusy
        }
        #expect(!idleTooEarly)
        #expect(isDone(a) && isDone(b) && isDone(c))
        #expect(toolLog == ["start", "end", "start", "end", "start", "end"])
    }

    @Test func removedAndStoppedGamesAreNotBuilt() async throws {
        let a = try item("Aaa"), b = try item("Bbb"), c = try item("Ccc")
        build([a, b, c])
        model.remove(b)
        model.stop(c)
        #expect(c.status == .cancelled)
        try await wait("queue") { !model.isBusy }
        #expect(isDone(a))
        #expect(!isDone(b) && !isDone(c))
        #expect(toolLog.count == 2)
    }

    @Test func stopAllEmptiesTheQueue() async throws {
        let games = [try item("Aaa"), try item("Bbb"), try item("Ccc")]
        build([games[0], games[1]])
        build([games[2]])
        try await wait("start") { games[0].status == .building }
        model.stopAll()
        try await wait("stop") { !model.isBusy }
        #expect(!games.contains(where: isDone))
        #expect(games[1].status == .idle && games[2].status == .idle)
        // The queue works again afterwards.
        build([games[1]])
        try await wait("queue") { !model.isBusy }
        #expect(isDone(games[1]))
    }

    @Test func buildWithoutTheCardIsNotDone() async throws {
        let a = try item("Aaa")
        let root = model.sdCardRoot
        defer { model.sdCardRoot = root }
        model.sdCardRoot = folder.appendingPathComponent("no-card")
        model.afterBuild = .sdCard
        build([a])
        try await wait("queue") { !model.isBusy }
        guard case .failed = a.status else { return #expect(Bool(false), "status is \(a.status)") }
        #expect(FileManager.default.fileExists(atPath: model.outputURL(for: a).deletingLastPathComponent().path))
    }

    @Test func buildCopiesRomAndSettings() async throws {
        let a = try item("Aaa")
        let root = model.sdCardRoot
        defer { model.sdCardRoot = root }
        let card = folder.appendingPathComponent("card")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        model.sdCardRoot = card
        model.afterBuild = .sdCard
        a.dsSettings.widescreen = 2
        model.putNdsRom(a)
        model.putNdsRom(a)  // already copying: ignored
        build([a])          // waits for that copy
        #expect(a.status == .queued)
        try await wait("queue") { !model.isBusy }
        #expect(isDone(a), "\(a.status)")
        #expect(try Data(contentsOf: card.appendingPathComponent("roms/nds/Aaa.nds")) == Data(contentsOf: a.rom.url))
        let ini = card.appendingPathComponent("_nds/ntr-forwarder/gamesettings/Aaa.nds.ini")
        #expect(try String(contentsOf: ini, encoding: .utf8).contains("WIDESCREEN = 2"))
        a.dsSettings = DsGameSettings()
        build([a])
        try await wait("queue") { !model.isBusy }
        #expect(try String(contentsOf: ini, encoding: .utf8).contains("WIDESCREEN = -1"))
    }

    @Test func anotherFileWithTheSameNameIsKept() async throws {
        let a = try item("Aaa")
        try FileManager.default.createDirectory(at: model.outputFolder, withIntermediateDirectories: true)
        let other = model.outputFolder.appendingPathComponent("Aaa.cia")
        try Data("someone else's".utf8).write(to: other)
        #expect(model.builtCia(a) == nil)
        build([a])
        try await wait("queue") { !model.isBusy }
        #expect(isDone(a))
        #expect(model.builtCia(a)?.lastPathComponent == String(format: "Aaa [%05X].cia", try #require(a.uniqueId)))
        #expect(try Data(contentsOf: other) == Data("someone else's".utf8))
    }

    // MARK: QR sheet

    @Test func openQrSheetIsNotReplaced() async throws {
        let file = try rom("Aaa")
        model.showQr([file], title: "first")
        let open = try #require(model.qrInstall).state
        model.showQr([file], title: "second")
        #expect(model.qrInstall?.title == "first")
        #expect(model.qrInstall?.state === open)
        model.closeQrInstall()
        #expect(model.isBusy)  // the second one still comes
        try await wait("second sheet") { model.qrInstall?.title == "second" }
        model.closeQrInstall()
        #expect(!model.isBusy)
    }

    // MARK: Adding

    @Test func stopReachesEveryBatch() async throws {
        let first = try (0..<30).map { try rom("First \($0)") }
        model.add(first)
        model.add([try rom("Second")])
        model.stopAdding()
        try await wait("adding") { model.addingRemaining == 0 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.items.count < 2)
        #expect(model.addingRemaining == 0)
    }

    // MARK: Project list

    @Test func unreadableListIsMovedAside() throws {
        try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
        let damaged = Data("{ \"games\": [ { \"rom\": 5 } ] }".utf8)
        try damaged.write(to: queueFile)
        let message = QueueStore.restore(into: model)
        #expect(message != nil)
        QueueStore.save(model)
        let kept = try FileManager.default.contentsOfDirectory(at: AppPaths.support, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("queue-unreadable") }
        defer { for file in kept { try? FileManager.default.removeItem(at: file) } }
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: try #require(kept.first)) == damaged)
    }

    @Test func missingFilesStayInTheProject() throws {
        let a = try item("Aaa")
        let icon = folder.appendingPathComponent("usb/icon.png")
        a.iconImage = icon
        QueueStore.save(model)
        model.items = []
        #expect(QueueStore.restore(into: model) == nil)
        let restored = try #require(model.items.first)
        #expect(restored.iconImage == icon)
        #expect(restored.blocker?.contains("icon.png") == true)
        #expect(!restored.canBuild)
        restored.iconImage = nil
        #expect(restored.canBuild)
    }

    @Test func missingRomBringsItsProjectBack() async throws {
        let a = try item("Aaa")
        a.shortTitle = "My title"
        a.uniqueIdText = "FF555"
        QueueStore.save(model)
        model.items = []
        let away = folder.appendingPathComponent("away.nds")
        try FileManager.default.moveItem(at: a.rom.url, to: away)
        #expect(QueueStore.restore(into: model) == nil)
        #expect(model.items.isEmpty)
        #expect(QueueStore.unresolved.count == 1)
        try FileManager.default.moveItem(at: away, to: a.rom.url)
        model.add([a.rom.url])
        try await wait("adding") { !model.items.isEmpty && model.addingRemaining == 0 }
        #expect(model.items.first?.shortTitle == "My title")
        #expect(model.items.first?.uniqueIdText == "FF555")
        #expect(QueueStore.unresolved.isEmpty)
    }
}
