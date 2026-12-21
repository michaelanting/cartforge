import AppKit
import Foundation

/// Looks for a newer release on GitHub. Needs a public repository: the API does not show releases
/// of a private one without signing in.
@MainActor
enum UpdateChecker {
    private static let api = URL(string: "https://api.github.com/repos/michaelanting/cartforge/releases/latest")!
    private static let lastCheckKey = "lastUpdateCheck"

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// On launch at most once a day, silently unless there is an update.
    static func checkInBackground() {
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check(manual: false) }
    }

    static func check(manual: Bool) async {
        UserDefaults.standard.set(Date(), forKey: lastCheckKey)
        var request = URLRequest(url: api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = release["tag_name"] as? String else {
            if manual {
                show(String(localized: "Geen release gevonden"),
                     String(localized: "Er staat nog geen release op GitHub, of de repository is privé."))
            }
            return
        }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard isNewer(latest, than: currentVersion) else {
            if manual {
                show(String(localized: "Je bent bij"), String(localized: "Versie \(currentVersion) is de nieuwste."))
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Versie \(latest) is beschikbaar")
        alert.informativeText = String(localized: "Je hebt versie \(currentVersion).")
        alert.addButton(withTitle: String(localized: "Bekijk op GitHub"))
        alert.addButton(withTitle: String(localized: "Later"))
        if alert.runModal() == .alertFirstButtonReturn, let page = (release["html_url"] as? String).flatMap(URL.init) {
            NSWorkspace.shared.open(page)
        }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = { (v: String) in v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
