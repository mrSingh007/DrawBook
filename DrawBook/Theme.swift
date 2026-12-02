import SwiftUI
import UIKit

enum Theme {
    static let accent = adaptive(light: (0.22, 0.37, 0.30), dark: (0.55, 0.75, 0.64))
    static let ink = adaptive(light: (0.16, 0.20, 0.18), dark: (0.91, 0.93, 0.90))
    static let secondary = adaptive(light: (0.43, 0.46, 0.42), dark: (0.64, 0.67, 0.63))
    static let background = adaptive(light: (0.96, 0.95, 0.92), dark: (0.09, 0.10, 0.09))
    static let sidebar = adaptive(light: (0.92, 0.93, 0.89), dark: (0.13, 0.15, 0.14))
    /// Raised chrome such as cards, search fields, and toolbars.
    static let surface = adaptive(light: (1, 1, 1), dark: (0.19, 0.21, 0.20))
    /// Outlines color swatches so black stays visible on dark chrome and white on light chrome.
    static let swatchRing = adaptive(light: (0.62, 0.64, 0.61), dark: (0.55, 0.58, 0.55))
    /// The desk behind the paper on the drawing canvas. Pages themselves stay white.
    static let desk = UIColor(dynamic: (0.91, 0.92, 0.90), dark: (0.06, 0.07, 0.06))

    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor(dynamic: light, dark: dark))
    }
}

private extension UIColor {
    convenience init(dynamic light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) {
        self.init { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
}

/// The app-wide appearance the user picks in the library sidebar.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, dark, light

    static let preferenceKey = "appearanceMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Default"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .dark: return .dark
        case .light: return .light
        }
    }

    /// Applies the style to every window so UIKit views, sheets, and popovers follow it too.
    /// `.unspecified` hands control back to the iPad's own setting.
    @MainActor
    func apply() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows { window.overrideUserInterfaceStyle = interfaceStyle }
        }
    }
}

struct ShareFile: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

extension PaperStyle {
    var symbol: String {
        switch self {
        case .blank: return "rectangle"
        case .ruled: return "line.3.horizontal"
        case .grid: return "square.grid.3x3"
        case .dotted: return "circle.grid.3x3"
        }
    }
}
