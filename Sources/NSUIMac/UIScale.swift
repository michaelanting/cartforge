import SwiftUI

/// The app's display size: every text style scales with it, and controls grow with it.
enum UIScale: Double, CaseIterable, Identifiable {
    case standard = 1.0, large = 1.15, extraLarge = 1.3

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .standard: "Standaard"
        case .large: "Groot"
        case .extraLarge: "Extra groot"
        }
    }

    var controlSize: ControlSize { self == .standard ? .regular : .large }

    /// The stored value as a case; 0 (never set) is the standard size.
    static func nearest(_ value: Double) -> UIScale {
        guard value > 0 else { return .standard }
        return allCases.min { abs($0.rawValue - value) < abs($1.rawValue - value) } ?? .standard
    }
}

extension View {
    /// Larger controls for the larger display sizes. Only on content: the toolbar keeps the
    /// system's own size (round glass buttons), which an explicit size would override.
    @MainActor func scaledControls() -> some View {
        modifier(ScaledControls())
    }
}

private struct ScaledControls: ViewModifier {
    func body(content: Content) -> some View {
        if AppModel.shared.uiScale == .standard {
            content
        } else {
            content.controlSize(AppModel.shared.uiScale.controlSize)
        }
    }
}

/// Text styles at the app's display size (macOS point sizes times the scale).
@MainActor
enum F {
    private static var scale: CGFloat { AppModel.shared.uiScale.rawValue }
    private static func size(_ base: CGFloat) -> CGFloat { (base * scale).rounded() }

    static var body: Font { .system(size: size(13)) }
    static var callout: Font { .system(size: size(12)) }
    static var subheadline: Font { .system(size: size(11)) }
    static var caption: Font { .system(size: size(10)) }
    static var caption2: Font { .system(size: size(10)) }
    static var headline: Font { .system(size: size(13), weight: .semibold) }
    static var title3: Font { .system(size: size(15)) }
    static var title2: Font { .system(size: size(17)) }
}
