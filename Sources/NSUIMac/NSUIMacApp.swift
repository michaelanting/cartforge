import AppKit
import SwiftUI

@main
struct NSUIMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = InjectModel.shared

    var body: some Scene {
        Window("NSUI for Mac", id: "main") {
            InjectView(model: model)
                .frame(minWidth: 780, minHeight: 560)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open ROM…") {
                    if let url = chooseFile(["gb", "gbc", "gba", "nds"], message: "Kies een ROM") { model.load(url) }
                }
                .keyboardShortcut("o")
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
        // A ROM path as argument, e.g. `open -a "NSUI for Mac" --args game.gba`.
        if let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            Task { @MainActor in InjectModel.shared.load(URL(fileURLWithPath: path)) }
        }
    }

    /// Files dropped on the Dock icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in InjectModel.shared.load(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
