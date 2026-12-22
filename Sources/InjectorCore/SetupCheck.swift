import Foundation

/// Whether a setup step is done, as far as the app can tell from here.
public enum SetupState: String, Sendable {
    case done, needed
    /// Cannot be checked now (no 3DS or card reachable); never shown as a problem.
    case unknown
}

/// Checks of the one-time setup on the 3DS's SD card.
public enum SetupCheck {
    /// The DS Game Forwarder pack: nds-bootstrap in `/_nds/` on the card. A card that cannot be read
    /// gives `unknown`, not `needed`.
    public static func forwarderPack(on access: SdAccess) async -> SetupState {
        guard let root = try? await access.list("/") else { return .unknown }
        guard root.contains(where: { $0.lowercased() == "_nds" }) else { return .needed }
        guard let names = try? await access.list("/_nds") else { return .unknown }
        let hasBootstrap = names.contains { $0.lowercased().hasPrefix("nds-bootstrap") && $0.lowercased().hasSuffix(".nds") }
        return hasBootstrap ? .done : .needed
    }
}
