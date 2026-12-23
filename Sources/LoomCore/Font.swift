import Foundation

enum LoomFontFallback {
    static func monospaced<Face>(
        bold: Bool,
        named: (String) -> Face?,
        fixedPitch: @autoclosure () -> Face?,
        system: @autoclosure () -> Face
    ) -> Face {
        named(bold ? "Menlo-Bold" : "Menlo-Regular") ?? fixedPitch() ?? system()
    }
}

final class LoomSlantedFaces {
    static let shared = LoomSlantedFaces()
    static let limit = 64

    private let lock = NSLock()
    private var faces: [ObjectIdentifier: (upright: LoomFont, slanted: LoomFont)] = [:]

    func slanted(_ font: LoomFont, make: () -> LoomFont) -> LoomFont {
        let key = ObjectIdentifier(font)
        lock.lock()
        let known = faces[key]?.slanted
        lock.unlock()
        if let known { return known }
        let made = make()
        lock.lock()
        defer { lock.unlock() }
        if faces.count >= Self.limit { faces.removeAll() }
        faces[key] = (font, made)
        return made
    }
}

final class LoomKeptFaces {
    static let monospaced = LoomKeptFaces()
    static let designed = LoomKeptFaces()
    static let limit = 64
    static let attempts = 10

    private let lock = NSLock()
    private var fonts: [String: LoomFont] = [:]

    func resolve(_ make: () -> LoomFont?) -> LoomFont? {
        for attempt in 0..<Self.attempts {
            guard let font = make() else { continue }
            let face = font.fontName
            guard !face.isEmpty else { continue }
            lock.lock()
            defer { lock.unlock() }
            if attempt > 0 || fonts[face] == nil {
                if fonts.count >= Self.limit { fonts.removeAll() }
                fonts[face] = font
            }
            return font
        }
        return nil
    }
}

#if !canImport(AppKit)
extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = nil
}

public final class LoomFont: Hashable {
    public let fontName: String
    public let pointSize: CGFloat
    public let ascender: CGFloat
    public let descender: CGFloat
    public let leading: CGFloat
    public let capHeight: CGFloat
    public let isMonospaced: Bool

    public convenience init(name: String, size: CGFloat, ascender: CGFloat, descender: CGFloat, leading: CGFloat = 0, capHeight: CGFloat) {
        self.init(name: name, size: size, ascender: ascender, descender: descender, leading: leading, capHeight: capHeight, isMonospaced: false)
    }

    public init(name: String, size: CGFloat, ascender: CGFloat, descender: CGFloat, leading: CGFloat = 0, capHeight: CGFloat, isMonospaced: Bool) {
        fontName = name
        pointSize = size
        self.ascender = ascender
        self.descender = descender
        self.leading = leading
        self.capHeight = capHeight
        self.isMonospaced = isMonospaced
    }

    static var hasNativeBaselineReference: Bool { false }
    public var lineAscent: CGFloat { ascender }
    public var lineDescent: CGFloat { -descender }
    var baselineLineHeight: CGFloat { floor(ascender - descender) }
    var baselineCapHeight: CGFloat { capHeight }
    var baselineReferenceFont: LoomFont? { nil }

    public static func == (lhs: LoomFont, rhs: LoomFont) -> Bool {
        lhs.fontName == rhs.fontName && lhs.pointSize == rhs.pointSize && lhs.ascender == rhs.ascender && lhs.descender == rhs.descender
            && lhs.leading == rhs.leading && lhs.capHeight == rhs.capHeight && lhs.isMonospaced == rhs.isMonospaced
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fontName)
        hasher.combine(pointSize)
        hasher.combine(isMonospaced)
    }
}
#endif
