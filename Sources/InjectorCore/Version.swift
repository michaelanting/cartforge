import Foundation

/// Version numbers such as "0.5.1": compared part by part, missing parts count as 0.
public enum Version {
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = { (v: String) in v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// The page the update check opens: only CartForge's own release pages on GitHub, whatever the API
/// answered; anything else opens the latest release page.
public enum ReleasePage {
    public static let latest = URL(string: "https://github.com/michaelanting/cartforge/releases/latest")!

    public static func url(from text: String?) -> URL {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/michaelanting/cartforge/releases/") else { return latest }
        return url
    }
}
