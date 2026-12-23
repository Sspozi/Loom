import Foundation
import LoomCore
#if os(Windows)
import WinSDK
#endif

struct Ink: Hashable {
    var r, g, b, a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(rgb: UInt32, _ alpha: Double = 1) {
        self.init(Double(rgb >> 16 & 0xff) / 255, Double(rgb >> 8 & 0xff) / 255, Double(rgb & 0xff) / 255, alpha)
    }

    init(rgba: UInt32) { self.init(rgb: rgba >> 8, Double(rgba & 0xff) / 255) }

    static let clear = Ink(0, 0, 0, 0)

    var packed: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((max(0, min(1, v)) * 255).rounded()) }
        return byte(r) << 24 | byte(g) << 16 | byte(b) << 8 | byte(a)
    }

    func faded(_ k: Double) -> Ink { Ink(r, g, b, a * k) }
    func opaque(_ alpha: Double) -> Ink { Ink(r, g, b, alpha) }

    func mixed(_ o: Ink, _ t: Double) -> Ink { Ink(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t, a + (o.a - a) * t) }

    var hsb: (h: Double, s: Double, b: Double) {
        let c = LoomHSBColor(red: r, green: g, blue: b)
        return (c.hue, c.saturation, c.brightness)
    }

    init(h: Double, s: Double, v: Double, a: Double) {
        let c = LoomHSBColor(hue: h, saturation: s, brightness: v).rgb
        self.init(c.red, c.green, c.blue, a)
    }

    private init(_ c: [Double]) { self.init(c[0], c[1], c[2], c[3]) }
    private var components: [Double] { [r, g, b, a] }

    func shaded(_ k: Double) -> Ink {
        let value = max(r, g, b)
        guard value > 0 else { return self }
        let ratio = min(1, value * k) / value
        return Ink(r * ratio, g * ratio, b * ratio, a)
    }

    func mixedPremultiplied(_ o: Ink, _ t: Double) -> Ink {
        let alpha = a + (o.a - a) * t
        guard alpha > 0 else { return .clear }
        let nr = (r * a + (o.r * o.a - r * a) * t) / alpha
        let ng = (g * a + (o.g * o.a - g * a) * t) / alpha
        let nb = (b * a + (o.b * o.a - b * a) * t) / alpha
        return Ink(nr, ng, nb, alpha)
    }
    func blended(_ o: Ink, _ t: Double) -> Ink { Ink(ColorRef.blendedComponents(components, o.components, t)) }
    func blendedHSB(_ o: Ink, _ t: Double) -> Ink { Ink(ColorRef.blendedHSBComponents(components, o.components, t)) }
}

struct Face: Hashable {
    var family: String
    var size: Double
    var weight: Double
    var tabular = false
    var features: UInt16 = 0

    var flags: UInt32 { UInt32(features) << 16 | (tabular ? 8 : 0) }
}

enum SystemTheme {
    static var isDark = false
}

struct Palette {
    private struct Entry: Decodable {
        struct Font: Decodable {
            let size: Double
            let weight: String

            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                size = try values.decode(Double.self)
                weight = try values.decode(String.self)
            }
        }

        let colors: [String: String]
        let fonts: [String: Font]
        let isDark: Bool
    }

    private struct Slot: Decodable {
        let entry: Entry?

        init(from decoder: Decoder) throws {
            entry = try? decoder.container(keyedBy: Key.self).contains(Key(stringValue: "colors")) == true ? Entry(from: decoder) : nil
        }

        struct Key: CodingKey {
            let stringValue: String
            let intValue: Int? = nil

            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue _: Int) { nil }
        }
    }

    private(set) var colors: [String: Ink]
    private(set) var fonts = LoomThemeFonts.styles
    let isDark: Bool

    private static let base: [String: (UInt32, UInt32)] = [
        "text": (0x000000, 0xffffff), "secondary": (0x8e8e93, 0x8e8e93), "muted": (0x6e6e73, 0x98989d), "accent": (0x2481cc, 0x3e88f7), "accentText": (0xffffff, 0xffffff),
        "background": (0xefeff3, 0x1c1c1e), "groupedBackground": (0xefeff3, 0x1c1c1e), "surface": (0xf4f4f5, 0x2c2c2e), "card": (0xffffff, 0x242426), "separator": (0xe3e3e8, 0x3a3a3c),
        "red": (0xff3b30, 0xff453a), "green": (0x34c759, 0x30d158), "orange": (0xff9500, 0xff9f0a), "blue": (0x007aff, 0x0a84ff), "yellow": (0xffcc00, 0xffd60a),
        "purple": (0xaf52de, 0xbf5af2), "pink": (0xff2d55, 0xff375f), "gray": (0x8e8e93, 0x8e8e93), "teal": (0x30b0c7, 0x40c8e0), "indigo": (0x5856d6, 0x5e5ce6),
        "white": (0xffffff, 0xffffff), "black": (0x000000, 0x000000), "track": (0xe5e5ea, 0x3a3a3c), "highlight": (0xf0f0f3, 0x323236), "grayIcon": (0x9e9ea3, 0x7d7d82),
        "systemBlue": (0x007aff, 0x0a84ff), "systemTeal": (0x30b0c7, 0x40c8e0), "systemOrange": (0xff9500, 0xff9f0a), "systemYellow": (0xffcc00, 0xffd60a),
        "storyUnreadStart": (0x34c76f, 0x34c76f), "storyUnreadEnd": (0x3da1fd, 0x3da1fd), "storyRead": (0xd8d8e1, 0x55555a),
    ]

    private static let derived: [(String, String)] = [
        ("link", "accent"), ("chatName", "text"), ("chatListHover", "highlight"), ("sidebar", "background"), ("sidebarSelected", "clear"), ("sidebarIcon", "text"), ("sidebarText", "text"),
        ("sidebarIconSelected", "accent"), ("sidebarTextSelected", "accent"), ("sidebarBadge", "accent"), ("sidebarBadgeMuted", "grayIcon"),
        ("searchField", "surface"), ("searchFieldFocused", "surface"), ("searchFieldBorder", "separator"), ("onlineDot", "accent"), ("accentIcon", "accent"), ("delivery", "accentIcon"), ("draftLabel", "red"),
        ("chatListService", "secondary"), ("chatListPreview", "secondary"), ("chatListDate", "secondary"), ("chatListArchiveName", "text"), ("sectionBar", "surface"), ("sectionBarText", "secondary"),
        ("accentFill", "accent"), ("panelBackground", "card"), ("boxTitle", "text"), ("rowText", "text"), ("controlOff", "grayIcon"), ("toggleOff", "track"), ("disabledTrack", "track"),
        ("buttonHover", "highlight"), ("buttonRipple", "highlight"), ("dangerHover", "highlight"), ("divider", "background"), ("shadowLine", "separator"),
        ("tooltip", "background"), ("tooltipText", "text"), ("tooltipBorder", "separator"), ("toast", "background"), ("toastText", "text"),
        ("filledButton", "accent"), ("accentHighlight", "accent"), ("filledButtonHover", "accentHighlight"), ("filledButtonText", "accentText"),
    ]

    init(file: URL?, name: String) throws {
        let entries = try file.map { try JSONDecoder().decode([String: Slot].self, from: Data(contentsOf: $0)).compactMapValues(\.entry) } ?? [:]
        let entry = entries[name]
        if entry == nil, let file { throw Failure("no theme \(name) in \(file.path); available: \(entries.keys.sorted().joined(separator: ", "))") }
        let dark = entry?.isDark ?? (name == "Night" || name == "dark")
        isDark = dark
        colors = Self.base.mapValues { Ink(rgb: dark ? $0.1 : $0.0) }
        colors["clear"] = .clear
        colors["overlay"] = Ink(rgb: 0, dark ? 0.6 : 0.4)
        for (key, text) in entry?.colors ?? [:] {
            guard text.hasPrefix("#"), let value = UInt32(text.dropFirst(), radix: 16) else { throw Failure("bad color \(text) for \(key)") }
            colors[key] = text.count > 7 ? Ink(rgba: value) : Ink(rgb: value)
        }
        for (key, font) in entry?.fonts ?? [:] { fonts[key] = (CGFloat(font.size), font.weight) }
        for (key, source) in Self.derived where colors[key] == nil { colors[key] = colors[source] }
    }

    mutating func apply(tokens layers: [Value?]) {
        let base = self
        for (name, ref) in ColorRef.tokenOverrides(in: layers) {
            if let ink = base.resolve(ref) { colors[name] = ink }
        }
    }

    func ink(_ ref: ColorRef?, _ fallback: String) -> Ink { ref.flatMap(resolve) ?? colors[fallback] ?? Ink(0, 0, 0) }
    func ink(_ ref: ColorRef?) -> Ink? { ref.flatMap(resolve) }

    var identity: Int {
        var hasher = Hasher()
        hasher.combine(isDark)
        hasher.combine(colors)
        hasher.combine(fonts.mapValues { "\($0.0) \($0.1)" })
        return hasher.finalize()
    }

    static let system = ".SystemUIFont"

    #if os(macOS) || os(Linux)
    private static let medium = 501.0
    #else
    private static let medium = 500.0
    #endif

    #if os(macOS)
    static let monospaced = ".AppleSystemUIFontMonospaced"
    static let serif = ".AppleSystemUIFontSerif"
    static let rounded = ".AppleSystemUIFontRounded"
    #elseif os(Windows)
    static let monospaced = "Consolas"
    static let serif = "Georgia"
    static let rounded = system
    #else
    static let monospaced = "DejaVu Sans Mono"
    static let serif = "DejaVu Serif"
    static let rounded = system
    #endif

    static func weight(_ name: String) -> Double {
        switch name {
        case "ultraLight": return 100
        case "thin": return 200
        case "light": return 300
        case "medium": return medium
        case "semibold": return 600
        case "bold": return 700
        case "heavy": return 800
        case "black": return 900
        default: return 400
        }
    }

    func face(_ spec: FontSpec) -> Face {
        let style = LoomThemeFonts.style(for: spec, in: fonts)
        var face = Face(family: Self.system, size: Double(style.size), weight: Self.weight(style.weight))
        face.tabular = spec.digits == true
        face.features = spec.featureSet
        if spec.monospaced == true || spec.designName == "monospaced" {
            face.family = Self.monospaced
        } else if spec.designName == "serif" {
            face.family = Self.serif
        } else if spec.designName == "rounded" {
            face.family = Self.rounded
        }
        return face
    }
}

extension Palette: LoomColorLookup {
    func named(_ token: String) -> Ink? { colors[token] }
    func literal(_ rgba: UInt32) -> Ink { Ink(rgba: rgba) }
    func faded(_ color: Ink, by opacity: Double) -> Ink { color.faded(opacity) }
    func opaque(_ color: Ink, alpha: Double) -> Ink { color.opaque(alpha) }
    func shaded(_ color: Ink, by factor: Double) -> Ink? { color.shaded(factor) }
    func mixed(_ from: Ink, _ to: Ink, at fraction: Double) -> Ink? { from.mixedPremultiplied(to, fraction) }
    func blended(_ from: Ink, _ to: Ink, at fraction: Double) -> Ink? { from.blended(to, fraction) }
    func blendedHSB(_ from: Ink, _ to: Ink, at fraction: Double) -> Ink? { from.blendedHSB(to, fraction) }
    func missing(_ token: String) { Log.missing("color", token) }
}

enum Log {
    static var verbose = false
    static var record: ((String) -> Void)?
    private static var seen = Set<String>()

    static func missing(_ kind: String, _ name: String) {
        if verbose { note("missing \(kind): \(name)") }
    }

    static func note(_ text: String) {
        guard verbose, seen.insert(text).inserted else { return }
        warn(text)
    }

    static func warn(_ text: String) {
        record?(text)
        #if os(Windows)
        guard let handle = GetStdHandle(STD_ERROR_HANDLE), handle != INVALID_HANDLE_VALUE else { return }
        #endif
        try? FileHandle.standardError.write(contentsOf: Data(("LoomDesktop: " + text + "\n").utf8))
    }
}
