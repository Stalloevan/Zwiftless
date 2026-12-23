import SwiftUI

/// The app icon's colors, used everywhere in the app, widget and floating window.
enum Brand {
    static let orange = Color(red: 1.0, green: 0.42, blue: 0.10)
    static let deep = Color(red: 0.86, green: 0.20, blue: 0.08)
    static let gradient = LinearGradient(colors: [orange, deep], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func grade(_ percent: Double) -> String {
        abs(percent) < 0.05 ? "0.0%" : String(format: "%+.1f%%", percent)
    }
}
