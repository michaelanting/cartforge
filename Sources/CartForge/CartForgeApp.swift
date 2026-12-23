import AppKit
import InjectorCore
import SwiftUI

@main
struct CartForgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private var model: AppModel { AppModel.shared }

    init() {
        // Before AppModel reads its preferences: carry data over from the old name.
        Migration.fromNsuiForMac()
    }

    var body: some Scene {
        Window("CartForge", id: "main") {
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
                CheckForUpdatesButton()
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
                Divider()
                Button("Vergeet ontbrekende projecten") { QueueStore.forgetUnresolved(model) }
                    .disabled(QueueStore.unresolved.isEmpty)
                    .help("Projecten waarvan de ROM niet te vinden was, worden niet meer bewaard")
            }
            CommandGroup(after: .sidebar) {
                Toggle("Groepeer per console", isOn: Binding(get: { model.groupBySystem },
                                                             set: { model.groupBySystem = $0 }))
                    .keyboardShortcut("g", modifiers: [.command, .control])
                Button(model.showsLog ? "Verberg log" : "Toon log") { model.showsLog.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }

        .commands {
            CommandGroup(replacing: .help) {
                OpenSetupButton()
                Divider()
                Link("CartForge op GitHub", destination: URL(string: "https://github.com/michaelanting/cartforge#readme")!)
                Link("Meld een probleem…", destination: URL(string: "https://github.com/michaelanting/cartforge/issues/new")!)
                Divider()
                Link("3DS hacks guide", destination: URL(string: "https://3ds.hacks.guide")!)
            }
        }

        Window("CartForge instellen", id: "setup") {
            SetupWindow(model: model)
        }
        .windowResizability(.contentSize)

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
            var messages = [QueueStore.restore(into: AppModel.shared)].compactMap { $0 }
            // Warm the checksum cache for restored projects in the background, so later ID checks
            // in the project page never read a whole ROM on the main actor.
            let roms = AppModel.shared.items.map(\.rom)
            Task.detached(priority: .utility) { for rom in roms { _ = IdRegistry.key(for: rom) } }
            if !QueueStore.unresolved.isEmpty {
                messages.append(String(localized: "Deze projecten zijn niet geladen omdat hun ROM niet te vinden is (bijvoorbeeld op een schijf die niet is aangesloten). Ze blijven bewaard en komen terug zodra de ROM er weer is:") + "\n\n" + QueueStore.unresolvedNames.joined(separator: "\n"))
            }
            if !messages.isEmpty { AppModel.shared.alert = messages.joined(separator: "\n\n") }
            AppUpdater.shared.start()
        }
        AppPaths.removeStaleJobs()
        // Keep the project list on disk also when the app does not quit normally.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in QueueStore.save(AppModel.shared) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { QueueStore.save(AppModel.shared) }
        }
        // ROM paths as arguments, e.g. `open -a "CartForge" --args game.gba`. Values of options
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

    /// Quitting mid-build or mid-copy leaves a broken file on the 3DS side: ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard AppModel.shared.isBusy else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = String(localized: "CartForge is nog bezig")
            alert.informativeText = String(localized: "Er wordt nog gebouwd of iets naar je 3DS gestuurd. Als je nu stopt, kan een half bestand achterblijven.")
            alert.addButton(withTitle: String(localized: "Ga door"))
            alert.addButton(withTitle: String(localized: "Stop toch"))
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { QueueStore.save(AppModel.shared) }
    }
}

/// The app was called "NSUI for Mac" (bundle ID nl.mlanting.nsui-mac, data folder NSUIMac).
enum Migration {
    private static let doneKey = "migratedFromNsuiForMac"
    private static let keys = ["ftpHost", "ftpPort", "afterBuild", "uploadNdsRom", "ciaFolderOnSd", "outputFolder",
                               "sdCardRoot", "systemDefaults", "lastUpdateCheck", "uploadCia"]

    /// 0.8.0 replaced the own daily GitHub check with Sparkle: keep the user's choice (on by
    /// default) as Sparkle's setting, so Sparkle never asks for it, and drop the old keys.
    static func updaterSettings() {
        let defaults = UserDefaults.standard
        if let checked = defaults.object(forKey: "checkForUpdates") as? Bool {
            defaults.set(checked, forKey: "SUEnableAutomaticChecks")
        } else if defaults.object(forKey: "SUEnableAutomaticChecks") == nil {
            defaults.set(true, forKey: "SUEnableAutomaticChecks")
        }
        defaults.removeObject(forKey: "checkForUpdates")
        defaults.removeObject(forKey: "lastUpdateCheck")
    }

    static func fromNsuiForMac() {
        AppPaths.migrateLegacyFolder()
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        if let old = UserDefaults(suiteName: "nl.mlanting.nsui-mac") {
            for key in keys where defaults.object(forKey: key) == nil {
                if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
