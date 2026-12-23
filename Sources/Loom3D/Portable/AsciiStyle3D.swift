import Foundation
import LoomCore
import LoomSIMD

public enum AsciiNodeStyle: UInt8, CaseIterable {
    case standard = 0, water = 1, grass = 2, glow = 3, plain = 4, hero = 5, heroDetail = 6, standardDetail = 7

    public static let names: [String: AsciiNodeStyle] = ["standard": .standard, "none": .standard, "water": .water, "grass": .grass, "foliage": .grass, "glow": .glow, "plain": .plain, "hero": .hero]

    static func parse(_ v: Value?) -> UInt8 {
        guard let s = v?.asString else { return 0 }
        return names[s]?.rawValue ?? 0
    }
}

enum AsciiColor {
    static func linear(_ c: Float) -> Float { pow(max(c, 0), 2.2) }

    static func oklab(_ rgb: F3) -> F3 {
        let r = linear(rgb.x), g = linear(rgb.y), b = linear(rgb.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return F3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                  1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                  0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}
