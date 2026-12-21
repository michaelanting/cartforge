import AppKit
import SwiftUI

@main
struct NSUIMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("NSUI for Mac", id: "main") {
            ContentView(model: model)
                .font(F.body)
                .controlSize(model.uiScale.controlSize)
                .frame(minWidth: 900 * model.uiScale.rawValue, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("ROMs toevoegen…") { model.openRoms() }
                    .keyboardShortcut("o")
            }
            CommandGroup(before: .toolbar) {
                Button("Groter") {
                    model.uiScale = UIScale.allCases.first { $0.rawValue > model.uiScale.rawValue } ?? model.uiScale
                }
                .keyboardShortcut("+")
                Button("Kleiner") {
                    model.uiScale = UIScale.allCases.last { $0.rawValue < model.uiScale.rawValue } ?? model.uiScale
                }
                .keyboardShortcut("-")
                Button("Standaardgrootte") { model.uiScale = .standard }
                    .keyboardShortcut("0")
                Divider()
            }
            CommandGroup(after: .sidebar) {
                Button(model.showsLog ? "Verberg log" : "Toon log") { model.showsLog.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView()
                .font(F.body)
                .controlSize(model.uiScale.controlSize)
        }
    }
}

/// A SwiftPM executable starts as a background process; this makes it a regular app with a
/// Dock icon and menu bar, also when run with `swift run`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated { QueueStore.restore(into: AppModel.shared) }
        // ROM paths as arguments, e.g. `open -a "NSUI for Mac" --args game.gba`.
        let paths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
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
