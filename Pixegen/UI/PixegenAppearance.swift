import AppKit
import SwiftUI

/// Settings › Appearance: follow the Mac, or stay light or dark. Dark is the default, which is how the app has always looked.
enum PixegenAppearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    static let defaultsKey = "pixegenAppearance"
    static var saved: Self {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .dark
    }

    /// Nil follows the Mac. SwiftUI's preferred scheme and `NSApp.appearance` both use this.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func apply() {
        NSApp.appearance = nsAppearance
        for window in NSApp.windows {
            window.contentView?.needsDisplay = true
        }
    }

    static func isLight(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    }

    /// A fill that stays the editor's gray in Dark and a light gray in Light.
    static func gray(dark: CGFloat, light: CGFloat) -> Color {
        Color(nsColor: nsGray(dark: dark, light: light))
    }

    static func nsGray(dark: CGFloat, light: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = isLight(appearance) ? light : dark
            return NSColor(srgbRed: value, green: value, blue: value, alpha: 1)
        }
    }

    static let lightSurround: CGFloat = 0.86
    static let lightCheckerboard: (base: CGFloat, alternate: CGFloat) = (0.85, 0.92)

    static let editorBackground = gray(dark: 0.14, light: 0.94)
    static let card = gray(dark: 0.22, light: 0.90)
}
