import Foundation
import LoomCore
import LoomGeometry

public enum LoomWallpaperMode: Equatable {
    case color(CGColor)
    case gradient([CGColor], rotation: CGFloat)
    case pattern(CGImage, size: CGSize, colors: [CGColor], intensity: CGFloat, rotation: CGFloat)

    public static func == (a: LoomWallpaperMode, b: LoomWallpaperMode) -> Bool {
        switch (a, b) {
        case let (.color(x), .color(y)): return x == y
        case let (.gradient(x, r1), .gradient(y, r2)): return x == y && r1 == r2
        case let (.pattern(i1, s1, c1, n1, r1), .pattern(i2, s2, c2, n2, r2)): return i1 === i2 && s1 == s2 && c1 == c2 && n1 == n2 && r1 == r2
        default: return false
        }
    }
}

extension LoomColorFilter {
    public func apply(_ color: CGColor) -> CGColor {
        guard !isIdentity, let c = LoomTheme.srgbComponents(color) else { return color }
        let filtered = apply(c).map { CGFloat($0) }
        return CGColor.loomSRGB(red: filtered[0], green: filtered[1], blue: filtered[2], alpha: filtered[3])
    }
}

public typealias FontSize = CGFloat

public extension FontSize {
    static let small: CGFloat = LoomThemeFontPlan.small
    static let short: CGFloat = LoomThemeFontPlan.short
    static let text: CGFloat = LoomThemeFontPlan.text
    static let title: CGFloat = LoomThemeFontPlan.title
    static let header: CGFloat = LoomThemeFontPlan.header
    static let huge: CGFloat = LoomThemeFontPlan.huge
}

public extension LoomFont {
    static func themed(_ size: FontSize, weight: LoomFontWeight, italic: Bool = false) -> LoomFont { LoomFontFamily.current.font(size, weight: weight, italic: italic) }
    static func normal(_ size: FontSize) -> LoomFont { LoomFontFamily.current.normal(size) }
    static func normalMonospaced(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular) }
    static func light(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .light) }
    static func italic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .regular, italic: true) }
    static func boldItalic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .medium, italic: true) }
    static func italicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular, italic: true) }
    static func semiboldItalicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold, italic: true) }
    static func semiboldMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold) }
    static func avatar(_ size: FontSize) -> LoomFont {
        if #available(macOS 10.15, *) { return LoomFontFamily.rounded.font(size, weight: .bold) }
        return LoomFont.named(LoomThemeFontPlan.roundedAvatarPostScript, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }
    static func digits(_ size: FontSize, weight: LoomFontWeight = .regular) -> LoomFont { LoomFontFamily.current.digits(size, weight: weight) }
    static func serif(_ size: FontSize, weight: LoomFontWeight = .regular, italic: Bool = false) -> LoomFont {
        LoomFontFamily.serif.font(size, weight: weight, italic: italic)
    }
    static func medium(_ size: FontSize) -> LoomFont { LoomFontFamily.current.medium(size) }
    static func semibold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func bold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func code(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .medium) }
}

public struct LoomFontFamily: Hashable {
    public let id: String
    private let text: (CGFloat, LoomFontWeight, Bool) -> LoomFont
    private let tabular: ((CGFloat, LoomFontWeight) -> LoomFont)?

    public init(id: String, font: @escaping (_ size: CGFloat, _ weight: LoomFontWeight, _ italic: Bool) -> LoomFont,
                digits: ((_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont)? = nil) {
        self.id = id
        self.text = font
        self.tabular = digits
    }

    public static let system = LoomFontFamily(id: "system", font: { size, weight, italic in
        styled(.systemFont(ofSize: size, weight: weight), italic: italic)
    }, digits: { .monospacedDigitSystemFont(ofSize: $0, weight: $1) })

    public static let rounded = designed("rounded")
    public static let serif = designed("serif")
    public static let monospaced = designed("monospaced")

    private static func designed(_ design: String) -> Self {
        Self(id: design, font: { size, weight, italic in
            let base = LoomFont.systemFont(ofSize: size, weight: weight)
            if LoomThemeFontPlan.isMonospacedDesign(design) { return styled(.loomMonospaced(ofSize: size, weight: weight), italic: italic) }
            let face = styled(base.designed(design, size: size), italic: italic)
            return LoomThemeFontPlan.shouldFallbackToBaseItalic(italic: italic, hasItalicDescriptor: face.hasItalicDescriptor) ? styled(base, italic: true) : face
        })
    }

    private static func styled(_ font: LoomFont, italic: Bool) -> LoomFont {
        italic ? font.italicized() : font
    }

    public init(id: String, postScriptName: String, styles: [(LoomFontWeight, String)]) {
        self.init(id: id, font: { size, weight, italic in
            LoomFont.named(LoomThemeFonts.faceName(postScriptName, styles: styles, weight: weight, italic: italic), size: size)
                ?? Self.system.font(size, weight: weight, italic: italic)
        })
    }

    public func font(_ size: CGFloat, weight: LoomFontWeight, italic: Bool = false) -> LoomFont {
        text(size, weight, italic)
    }

    public func normal(_ size: CGFloat) -> LoomFont { font(size, weight: .regular) }
    public func medium(_ size: CGFloat) -> LoomFont { font(size, weight: .medium) }
    public func bold(_ size: CGFloat) -> LoomFont { font(size, weight: .semibold) }

    private static let currentLock = NSLock()
    private static var storedCurrent = LoomFontFamily.system

    public static var current: LoomFontFamily {
        get {
            currentLock.lock()
            defer { currentLock.unlock() }
            return storedCurrent
        }
        set {
            currentLock.lock()
            storedCurrent = newValue
            currentLock.unlock()
        }
    }

    public func digits(_ size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        tabular?(size, weight) ?? text(size, weight, false).featured("tnum", size: size)
    }

    public static func == (lhs: LoomFontFamily, rhs: LoomFontFamily) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct LoomTheme {
    public var colors: [String: CGColor] {
        didSet { refreshIdentity() }
    }
    public var fontSizes: [String: (CGFloat, String)] {
        didSet { refreshIdentity() }
    }
    public var nativeFonts: [String: LoomFont] = [:] {
        didSet { refreshIdentity() }
    }
    public var fontFamily: LoomFontFamily? {
        didSet { refreshIdentity() }
    }
    public var isDark: Bool {
        didSet { refreshIdentity() }
    }
    public var colorFilter: LoomColorFilter? {
        didSet {
            if colorFilter?.isIdentity == true { colorFilter = nil }
            refreshIdentity()
        }
    }
    public private(set) var identity: Int
    private var holdsIdentity = false
    public var symbolsOnly = false
    public var images: ((String) -> CGImage?)?
    var contextImages: [String: CGImage]?
    public var icons: LoomIconSet?
    public var imageScale: CGFloat? = nil
    public var compactSegmentStyle: LoomCompactSegmentStyle?
    public var prefetchImages: (([String]) -> Void)?
    public var wallpaper: LoomWallpaperMode?
    public var wallpaperPhase = 0
    public var wallpaperProvider: (() -> (mode: LoomWallpaperMode?, phase: Int))?
    public var hostTextContentFilter: LoomHostTextContentFilter?

    public init(colors: [String: CGColor], fontSizes: [String: (CGFloat, String)]? = nil, isDark: Bool, images: ((String) -> CGImage?)? = nil) {
        self.colors = colors
        self.fontSizes = fontSizes ?? LoomThemeFonts.styles
        self.isDark = isDark
        self.images = images
        self.identity = LoomTheme.identity(colors, self.fontSizes, [:], isDark, nil, nil)
    }

    private mutating func refreshIdentity() {
        guard !holdsIdentity else { return }
        identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark, colorFilter, fontFamily)
    }

    mutating func restyle(colors: [String: CGColor], fontSizes: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], identity: Int) {
        holdsIdentity = true
        self.colors = colors
        self.fontSizes = fontSizes
        self.nativeFonts = nativeFonts
        holdsIdentity = false
        self.identity = identity
    }

    static func identity(_ colors: [String: CGColor], _ fonts: [String: (CGFloat, String)], _ nativeFonts: [String: LoomFont], _ dark: Bool, _ filter: LoomColorFilter?, _ family: LoomFontFamily?) -> Int {
        var colorHash = 0
        for (k, c) in colors {
            var h = Hasher()
            h.combine(k)
            h.combine(c.numberOfComponents)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in fonts {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(nativeFonts)
        h.combine(dark)
        h.combine(filter)
        h.combine(family)
        return h.finalize()
    }

    public func samePalette(_ other: LoomTheme) -> Bool {
        identity == other.identity && colorFilter == other.colorFilter && symbolsOnly == other.symbolsOnly && isDark == other.isDark && imageScale == other.imageScale && icons === other.icons
            && compactSegmentStyle == other.compactSegmentStyle && colors == other.colors && sameFonts(other)
    }

    func resolvedImageScale(fallback: CGFloat) -> CGFloat {
        max(1, imageScale ?? fallback)
    }

    public func sameFonts(_ other: LoomTheme) -> Bool {
        nativeFonts == other.nativeFonts && fontFamily == other.fontFamily && fontSizes.count == other.fontSizes.count && fontSizes.allSatisfy { k, v in other.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }
    }

    public static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor.loomSRGB(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    public static let light = LoomTheme(colors: [
        "text": rgb(0x000000), "secondary": rgb(0x8e8e93), "muted": rgb(0x6e6e73), "accent": rgb(0x2481cc), "accentText": rgb(0xffffff),
        "background": rgb(0xffffff), "groupedBackground": rgb(0xf4f4f5), "surface": rgb(0xf4f4f5), "card": rgb(0xffffff), "separator": rgb(0xe3e3e8),
        "red": rgb(0xff3b30), "green": rgb(0x34c759), "orange": rgb(0xff9500), "blue": rgb(0x007aff), "yellow": rgb(0xffcc00),
        "purple": rgb(0xaf52de), "pink": rgb(0xff2d55), "gray": rgb(0x8e8e93), "teal": rgb(0x30b0c7), "indigo": rgb(0x5856d6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0xe5e5ea), "overlay": rgb(0x000000, 0.4),
    ].merging(systemColors(dark: false)) { $1 }, isDark: false)

    public static let dark = LoomTheme(colors: [
        "text": rgb(0xffffff), "secondary": rgb(0x8e8e93), "muted": rgb(0x98989d), "accent": rgb(0x3e88f7), "accentText": rgb(0xffffff),
        "background": rgb(0x1c1c1e), "groupedBackground": rgb(0x1c1c1e), "surface": rgb(0x2c2c2e), "card": rgb(0x242426), "separator": rgb(0x3a3a3c),
        "red": rgb(0xff453a), "green": rgb(0x30d158), "orange": rgb(0xff9f0a), "blue": rgb(0x0a84ff), "yellow": rgb(0xffd60a),
        "purple": rgb(0xbf5af2), "pink": rgb(0xff375f), "gray": rgb(0x8e8e93), "teal": rgb(0x40c8e0), "indigo": rgb(0x5e5ce6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0x3a3a3c), "overlay": rgb(0x000000, 0.6),
    ].merging(systemColors(dark: true)) { $1 }, isDark: true)

    public func color(_ ref: ColorRef?, default d: String) -> CGColor {
        guard let ref = ref else { return colors[d] ?? LoomTheme.rgb(0) }
        return resolve(ref) ?? colors[d] ?? LoomTheme.rgb(0)
    }

    public func colorOrNil(_ ref: ColorRef?) -> CGColor? {
        guard let ref = ref else { return nil }
        return resolve(ref)
    }

    func resolve(_ ref: ColorRef) -> CGColor? {
        if case let .token(token) = ref, let color = colors[token] { return color }
        return LoomThemeColors(colors: colors, isDark: isDark, filter: colorFilter).resolve(ref)
    }

    static func mixedHSB(_ from: [Double], _ to: [Double], _ fraction: Double) -> CGColor? {
        guard let space = genericRGB else { return nil }
        return CGColor(colorSpace: space, components: ColorRef.mixedHSBComponents(from, to, fraction).map { CGFloat($0) })
    }

    static func srgbComponents(_ c: CGColor) -> [Double]? {
        guard let converted = c.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count == 4 else { return nil }
        return parts.map { Double($0) }
    }

    static func shaded(_ c: CGColor, _ amount: CGFloat) -> CGColor? {
        let key = LoomTheme.ShadeKey(color: c, amount: amount)
        if let cached = LoomTheme.shades[key] { return cached }
        let made = LoomTheme.brightness(c, amount)
        if LoomTheme.shades.count > 64 { LoomTheme.shades.removeAll() }
        LoomTheme.shades[key] = made
        return made
    }

    struct MixKey: Hashable {
        let from: CGColor
        let to: CGColor
        let fraction: CGFloat
    }

    static var mixes: [MixKey: CGColor] = [:]

    static func mixed(_ from: CGColor, _ to: CGColor, _ fraction: CGFloat) -> CGColor? {
        let key = MixKey(from: from, to: to, fraction: fraction)
        if let known = mixes[key] { return known }
        guard let blendSpace = genericRGB, let outputSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let a = from.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let b = to.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let x = a.components, let y = b.components, x.count == 4, y.count == 4,
              let blended = CGColor(colorSpace: blendSpace, components: (0..<4).map { x[$0] + (y[$0] - x[$0]) * fraction }),
              let made = blended.converted(to: outputSpace, intent: .defaultIntent, options: nil) else { return nil }
        if mixes.count > 64 { mixes.removeAll() }
        mixes[key] = made
        return made
    }

    struct ShadeKey: Hashable {
        let color: CGColor
        let amount: CGFloat
    }

    static var shades: [ShadeKey: CGColor] = [:]

    static func weight(_ name: String) -> LoomFontWeight {
        LoomTextMeasure.fontWeight(name)
    }

    public mutating func setNativeRichTruncationInk(_ ink: CGColor, for style: String) {
        colors[Self.nativeRichTruncationKey(style)] = ink
    }

    func nativeRichTruncationInk(_ style: String) -> ColorRef? {
        let key = Self.nativeRichTruncationKey(style)
        return colors[key].map { _ in .token(key) }
    }

    private static func nativeRichTruncationKey(_ style: String) -> String {
        "nativeRichTruncation." + style
    }

    func nativeFont(_ spec: FontSpec) -> LoomFont? {
        LoomThemeFonts.native(for: spec, in: nativeFonts) { $0.pointSize }
    }

    public func font(_ spec: FontSpec) -> LoomFont {
        if let nativeFont = nativeFont(spec) { return nativeFont }
        let style = LoomThemeFonts.style(for: spec, in: fontSizes)
        let size = style.size
        let weight = LoomTheme.weight(style.weight)
        let font: LoomFont
        switch LoomThemeFonts.source(of: spec) {
        case .digits: font = fontFamily?.digits(size, weight: weight) ?? LoomFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        case .monospaced: font = LoomFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .host: font = LoomTextMetrics.hostFont(size: size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        case .family: font = fontFamily?.font(size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        }
        let designed = LoomThemeFonts.design(of: spec).map { font.designed($0, size: size) } ?? font
        guard let features = spec.features else { return designed }
        return designed.featured(features, size: size)
    }
}

private struct LoomThemeColors: LoomColorLookup {
    let colors: [String: CGColor]
    let isDark: Bool
    let filter: LoomColorFilter?

    func named(_ token: String) -> CGColor? { colors[token] }

    func literal(_ rgba: UInt32) -> CGColor {
        let color = LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 0xff) / 255)
        return filter?.apply(color) ?? color
    }

    func faded(_ color: CGColor, by opacity: Double) -> CGColor { color.copy(alpha: color.alpha * CGFloat(opacity)) ?? color }
    func opaque(_ color: CGColor, alpha: Double) -> CGColor { color.copy(alpha: CGFloat(alpha)) ?? color }
    func shaded(_ color: CGColor, by factor: Double) -> CGColor? { LoomTheme.shaded(color, CGFloat(factor)) }

    func mixed(_ from: CGColor, _ to: CGColor, at fraction: Double) -> CGColor? {
        guard let a = LoomTheme.srgbComponents(from), let b = LoomTheme.srgbComponents(to) else { return nil }
        let c = ColorRef.mixedComponents(a, b, fraction).map { CGFloat($0) }
        return CGColor.loomSRGB(red: c[0], green: c[1], blue: c[2], alpha: c[3])
    }

    func blended(_ from: CGColor, _ to: CGColor, at fraction: Double) -> CGColor? { LoomTheme.mixed(from, to, CGFloat(fraction)) }

    func blendedHSB(_ from: CGColor, _ to: CGColor, at fraction: Double) -> CGColor? {
        guard let a = LoomTheme.srgbComponents(from), let b = LoomTheme.srgbComponents(to) else { return nil }
        return LoomTheme.mixedHSB(a, b, fraction)
    }
}

public struct LoomUIContext {
    #if DEBUG
    public struct LiveAppearance {
        let theme: (LoomTheme) -> LoomTheme
        let observe: (@escaping () -> Void) -> LoomLiveRevisions.Subscription

        public init(theme: @escaping (LoomTheme) -> LoomTheme,
                    observe: @escaping (@escaping () -> Void) -> LoomLiveRevisions.Subscription) {
            self.theme = theme
            self.observe = observe
        }
    }

    public var liveAppearance: LiveAppearance?
    #endif
    public var theme: LoomTheme
    public var localize: (String) -> String
    public var locale: Locale?
    public var timeZone: TimeZone?
    public var nativeControls: Set<NodeKind>
    public var makeNativeControl: LoomNativeControlFactory?
    public var measureNativeControl: LoomNativeControlMeasure?
    public var previewNativeControl: LoomNativeControlPreview?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?
    public var usesFrameTimers = false
    public var maximumElements = LoomRuntimeLimits.elements
    public var virtualizesLists = true
    public var libraries: LoomLibraries = .standard
    public var format: ((String, [Value]) -> String?)?
    public var textMenu: LoomTextMenuPresenter?
    public var profiler: LoomProfiler?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?

    public func makeEnvironment() -> LoomEnvironment {
        ContextEnvironment(self)
    }

    public init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], makeNativeControl: LoomNativeControlFactory? = nil, measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.theme = theme
        self.localize = localize
        self.nativeControls = nativeControls
        self.makeNativeControl = makeNativeControl
        self.measureNativeControl = measureNativeControl
    }
}

final class ContextEnvironment: LoomEnvironment, LoomTextFontProvider, LoomSpanTextLayout, LoomSeedObserver {
    var onSeed: ((Int) -> Void)?
    func seed(_ value: Int) { onSeed?(value) }
    var theme: LoomTheme {
        didSet { detachedTextSystem?.theme = theme }
    }
    weak var textSystem: TextSystem?
    private var detachedTextSystem: TextSystem?
    let localize: (String) -> String
    let locale: Locale?
    let timeZone: TimeZone?
    var loomLocale: Locale { locale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { timeZone ?? LoomEnvironmentDefaults.timeZone }
    let format: ((String, [Value]) -> String?)?
    init(_ context: LoomUIContext) {
        self.theme = context.theme
        self.localize = context.localize
        self.locale = context.locale
        self.timeZone = context.timeZone
        self.format = context.format
    }
    func localized(_ key: String) -> String { localize(key) }
    func formatted(_ key: String, _ args: [Value]) -> String? { format?(key, args) }
    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
        theme.font(FontSpec(style: style, size: size, weight: weight))
    }
    func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        if let textSystem {
            detachedTextSystem = nil
            return textSystem.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
        }
        let detached = detachedTextSystem ?? TextSystem(theme: theme, hostTextRegistry: nil)
        detachedTextSystem = detached
        return detached.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
    }
}

public final class LoomThemeStyle {
    private struct Applied {
        let baseIdentity: Int
        let baseColors: [String: CGColor]
        let baseFontSizes: [String: (CGFloat, String)]
        let baseNativeFonts: [String: LoomFont]
        let isDark: Bool
        let colorFilter: LoomColorFilter?
        let fontFamily: LoomFontFamily?
        let colors: [String: CGColor]
        let fontSizes: [String: (CGFloat, String)]
        let nativeFonts: [String: LoomFont]
        let identity: Int

        func matches(_ theme: LoomTheme) -> Bool {
            baseIdentity == theme.identity && isDark == theme.isDark && colorFilter == theme.colorFilter && fontFamily == theme.fontFamily && baseColors == theme.colors &&
                baseNativeFonts == theme.nativeFonts && baseFontSizes.count == theme.fontSizes.count &&
                baseFontSizes.allSatisfy { key, value in theme.fontSizes[key].map { $0.0 == value.0 && $0.1 == value.1 } ?? false }
        }
    }

    public let colors: [String: CGColor]
    public let fontSizes: [String: CGFloat]
    private let lock = NSLock()
    private var applied: Applied?
    private var computeCount = 0

    public init(colors: [String: CGColor] = [:], fontSizes: [String: CGFloat] = [:]) {
        self.colors = colors
        self.fontSizes = fontSizes
    }

    public var isEmpty: Bool { colors.isEmpty && fontSizes.isEmpty }

    var computations: Int {
        lock.lock()
        defer { lock.unlock() }
        return computeCount
    }

    public func apply(to theme: inout LoomTheme) {
        guard !isEmpty else { return }
        lock.lock()
        let known = applied
        lock.unlock()
        if let known, known.matches(theme) {
            theme.restyle(colors: known.colors, fontSizes: known.fontSizes, nativeFonts: known.nativeFonts, identity: known.identity)
            return
        }
        var colors = theme.colors
        for (key, color) in self.colors { colors[key] = color }
        var fonts = theme.fontSizes
        var native = theme.nativeFonts
        for (key, size) in fontSizes {
            fonts[key] = (size, theme.fontSizes[key]?.1 ?? "regular")
            native[key] = nil
        }
        let identity = LoomTheme.identity(colors, fonts, native, theme.isDark, theme.colorFilter, theme.fontFamily)
        let made = Applied(baseIdentity: theme.identity, baseColors: theme.colors, baseFontSizes: theme.fontSizes, baseNativeFonts: theme.nativeFonts,
                           isDark: theme.isDark, colorFilter: theme.colorFilter, fontFamily: theme.fontFamily, colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
        lock.lock()
        applied = made
        computeCount += 1
        lock.unlock()
        theme.restyle(colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
    }
}

extension LoomTheme {
    public static func usesDocumentTokens(_ meta: LoomRecord) -> Bool {
        meta["tokens"] != nil || meta["tokensState"]?.asString != nil
    }

    public func applyingDocumentTokens(_ meta: LoomRecord, state: Value? = nil) -> LoomTheme {
        let overrides = ColorRef.tokenOverrides(in: [meta["tokens"], state])
        guard !overrides.isEmpty else { return self }
        var colors = self.colors
        for (name, ref) in overrides {
            if let color = colorOrNil(ref) { colors[name] = color }
        }
        guard colors != self.colors else { return self }
        var theme = self
        theme.colors = colors
        return theme
    }
}
