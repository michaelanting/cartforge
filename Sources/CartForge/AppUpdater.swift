import AppKit
import InjectorCore
import Observation
import Sparkle
import SwiftUI

/// In-app updates with Sparkle. Sparkle checks the appcast on GitHub, shows its own window with the
/// release notes and installs only an update signed with CartForge's key (`SUPublicEDKey`).
/// Updates are never installed automatically (`SUAllowsAutomaticUpdates` is off), and CartForge
/// never restarts for an update while it is building or sending something to the 3DS.
///
/// Only runs from an app bundle with a feed in its Info.plist: not with `swift run`, not in a build
/// made with `CARTFORGE_UPDATES=0`, and not before the release key exists.
@MainActor
@Observable
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    /// Sparkle's go-ahead to install and restart, held while CartForge is busy.
    @ObservationIgnored private var pendingRelaunch: (() -> Void)?

    /// Sparkle runs (this build has a feed and a key).
    private(set) var isAvailable = false
    /// No check is running, so "Check for Updates…" can be used.
    private(set) var canCheckForUpdates = false
    /// An update is ready and waits until building and sending are done.
    private(set) var waitingToRelaunch = false

    /// Settings → General: look for updates once a day.
    var automaticallyChecks: Bool {
        get {
            access(keyPath: \.automaticallyChecks)
            return controller?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            withMutation(keyPath: \.automaticallyChecks) {
                controller?.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    /// At launch, before anything else asks for updates.
    func start() {
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        Migration.updaterSettings()
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self,
                                                      userDriverDelegate: nil)
        self.controller = controller
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { updater, _ in
            let canCheck = updater.canCheckForUpdates
            Task { @MainActor in AppUpdater.shared.canCheckForUpdates = canCheck }
        }
        controller.startUpdater()
        isAvailable = true
    }

    /// The menu item and the button under What's New.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Restarts for the waiting update once nothing needs CartForge to keep running.
    private func relaunchWhenIdle() {
        guard let relaunch = pendingRelaunch else { return }
        guard AppModel.shared.isBusy else {
            pendingRelaunch = nil
            waitingToRelaunch = false
            relaunch()
            return
        }
        withObservationTracking {
            _ = AppModel.shared.isBusy
        } onChange: {
            Task { @MainActor in AppUpdater.shared.relaunchWhenIdle() }
        }
    }

    private func showGitHubFallback() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Zoeken naar updates lukte niet")
        alert.informativeText = String(localized: "Je kunt de nieuwste versie ook zelf downloaden van GitHub.")
        alert.addButton(withTitle: String(localized: "Bekijk op GitHub"))
        alert.addButton(withTitle: String(localized: "Sluit"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(ReleasePage.latest)
        }
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    /// "Install and Relaunch" during a build or transfer: wait until it is done.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard AppModel.shared.isBusy else { return false }
        pendingRelaunch = installHandler
        waitingToRelaunch = true
        relaunchWhenIdle()
        return true
    }

    /// An update that is ready is installed when CartForge quits; quitting mid-work asks first
    /// (`applicationShouldTerminate`).
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        false
    }

    /// A check the user started that failed for another reason than "no update": Sparkle has
    /// shown its error; offer the release page as a way out.
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard updateCheck == .updates, let error = error as NSError?, error.domain == SUSparkleErrorDomain else { return }
        let harmless: Set<Int> = [Int(SUError.noUpdateError.rawValue), Int(SUError.installationCanceledError.rawValue),
                                  Int(SUError.installationAuthorizeLaterError.rawValue),
                                  Int(SUError.runningTranslocated.rawValue), Int(SUError.runningFromDiskImageError.rawValue)]
        guard !harmless.contains(error.code) else { return }
        showGitHubFallback()
    }
}

/// "Zoek naar updates…" in the CartForge menu and under What's New. Off while a check runs and in
/// builds without the updater.
struct CheckForUpdatesButton: View {
    private var updater: AppUpdater { AppUpdater.shared }

    var body: some View {
        Button("Zoek naar updates…") { updater.checkForUpdates() }
            .disabled(!updater.isAvailable || !updater.canCheckForUpdates)
    }
}
