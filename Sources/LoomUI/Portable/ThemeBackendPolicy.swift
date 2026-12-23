import Foundation

enum LoomThemeBackendPolicy {
    static func systemColors<Color>(blue: Color, teal: Color, orange: Color, yellow: Color) -> [String: Color] {
        ["systemBlue": blue, "systemTeal": teal, "systemOrange": orange, "systemYellow": yellow]
    }

    static func brightness(_ value: CGFloat, amount: CGFloat) -> CGFloat {
        value * amount
    }
}
