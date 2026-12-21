import AppKit
import SwiftUI

@main
struct NSUIMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("NSUI for Mac", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("ROMs toevoegen…") { model.openRoms() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .appInfo) {
                Button("Zoek naar updates…") { Task { await UpdateChecker.check(manual: true) } }
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Alles bouwen") { model.build(model.items) }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(model.buildable.isEmpty || model.isBuilding)
                Button("Back-up van alle saves…") { model.backupAllSaves() }
                    .disabled(model.sdAccess == nil || model.items.isEmpty)
                Button("Kijk wat op je 3DS staat") { model.refreshInstalled() }
                    .disabled(model.sdAccess == nil)
            }
            CommandGroup(after: .sidebar) {
                Button(model.showsLog ? "Verberg log" : "Toon log") { model.showsLog.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView()
        }
    }
}

/// A SwiftPM executable starts as a background process; this makes it a regular app with a
/// Dock icon and menu bar, also when run with `swift run`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated {
            QueueStore.restore(into: AppModel.shared)
            UpdateChecker.checkInBackground()
        }
        // ROM paths as arguments, e.g. `open -a "NSUI for Mac" --args game.gba`. Values of options
        // such as `-AppleLanguages "(en)"` are not files, so only existing files and folders count.
        let paths = CommandLine.arguments.dropFirst().filter {
            !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0)
        }
        if !paths.isEmpty {
            Task { @MainActor in AppModel.shared.add(paths.map { URL(fileURLWithPath: $0) }) }
        }
    }

    /// Files dropped on the Dock icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppModel.shared.add(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { QueueStore.save(AppModel.shared) }
    }
}
