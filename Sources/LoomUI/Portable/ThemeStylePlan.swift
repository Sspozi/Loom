import Foundation

final class LoomThemeStylePlan<Color: Equatable, Font: Equatable, Family: Equatable> {
    struct Base {
        let colors: [String: Color]
        let fontSizes: [String: (CGFloat, String)]
        let nativeFonts: [String: Font]
        let identity: Int
        let isDark: Bool
        let colorFilter: LoomColorFilter?
        let fontFamily: Family?

        func matches(_ other: Base) -> Bool {
            identity == other.identity && isDark == other.isDark && colorFilter == other.colorFilter &&
                fontFamily == other.fontFamily && colors == other.colors && nativeFonts == other.nativeFonts &&
                fontSizes.count == other.fontSizes.count && fontSizes.allSatisfy { key, value in
                    other.fontSizes[key].map { $0.0 == value.0 && $0.1 == value.1 } ?? false
                }
        }
    }

    struct Result {
        let colors: [String: Color]
        let fontSizes: [String: (CGFloat, String)]
        let nativeFonts: [String: Font]
        let identity: Int
    }

    let colors: [String: Color]
    let fontSizes: [String: CGFloat]
    private let lock = NSLock()
    private var applied: (base: Base, result: Result)?
    private var computeCount = 0

    init(colors: [String: Color], fontSizes: [String: CGFloat]) {
        self.colors = colors
        self.fontSizes = fontSizes
    }

    var isEmpty: Bool { colors.isEmpty && fontSizes.isEmpty }
    var computations: Int { lock.withLock { computeCount } }

    func resolve(
        _ base: Base,
        identity: ([String: Color], [String: (CGFloat, String)], [String: Font], Bool, LoomColorFilter?, Family?) -> Int
    ) -> Result {
        if let known = lock.withLock({ applied }), known.base.matches(base) {
            return known.result
        }
        var colors = base.colors
        for (key, color) in self.colors { colors[key] = color }
        var fonts = base.fontSizes
        var native = base.nativeFonts
        for (key, size) in fontSizes {
            fonts[key] = (size, base.fontSizes[key]?.1 ?? "regular")
            native[key] = nil
        }
        let made = Result(colors: colors, fontSizes: fonts, nativeFonts: native,
                          identity: identity(colors, fonts, native, base.isDark, base.colorFilter, base.fontFamily))
        lock.withLock {
            applied = (base, made)
            computeCount += 1
        }
        return made
    }
}
