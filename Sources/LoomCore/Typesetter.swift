import Foundation
#if canImport(AppKit)
import AppKit

public typealias LoomFont = CTFont

public struct LoomFontWeight: Hashable, Comparable {
    public let rawValue: CGFloat

    public init(rawValue: CGFloat) { self.rawValue = rawValue }

    public static let ultraLight = LoomFontWeight(rawValue: NSFont.Weight.ultraLight.rawValue)
    public static let thin = LoomFontWeight(rawValue: NSFont.Weight.thin.rawValue)
    public static let light = LoomFontWeight(rawValue: NSFont.Weight.light.rawValue)
    public static let regular = LoomFontWeight(rawValue: NSFont.Weight.regular.rawValue)
    public static let medium = LoomFontWeight(rawValue: NSFont.Weight.medium.rawValue)
    public static let semibold = LoomFontWeight(rawValue: NSFont.Weight.semibold.rawValue)
    public static let bold = LoomFontWeight(rawValue: NSFont.Weight.bold.rawValue)
    public static let heavy = LoomFontWeight(rawValue: NSFont.Weight.heavy.rawValue)
    public static let black = LoomFontWeight(rawValue: NSFont.Weight.black.rawValue)

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var native: NSFont.Weight { NSFont.Weight(rawValue) }
}

public extension LoomFont {
    static var systemFontSize: CGFloat { NSFont.systemFontSize }

    static func systemFont(ofSize size: CGFloat) -> LoomFont { NSFont.systemFont(ofSize: size) as LoomFont }
    static func systemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont { NSFont.systemFont(ofSize: size, weight: weight.native) as LoomFont }
    static func boldSystemFont(ofSize size: CGFloat) -> LoomFont { NSFont.boldSystemFont(ofSize: size) as LoomFont }
    static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight.native) as LoomFont
    }
    static func monospacedSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        if #available(macOS 10.15, *), let font = systemMonospaced(ofSize: size, weight: weight) { return font }
        return monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
    static func named(_ name: String, size: CGFloat) -> LoomFont? { NSFont(name: name, size: size).map { $0 as LoomFont } }
    static func register(_ file: URL) { CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil) }
    static func attribute(_ value: Any?) -> LoomFont? { (value as? NSFont).map { $0 as LoomFont } }

    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        if #available(macOS 10.15, *), let font = systemMonospaced(ofSize: size, weight: weight) { return font }
        return LoomFontFallback.monospaced(
            bold: weight >= .semibold,
            named: { named($0, size: size) },
            fixedPitch: fixedPitch(ofSize: size),
            system: systemFont(ofSize: size, weight: weight)
        )
    }

    @available(macOS 10.15, *)
    private static func systemMonospaced(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont? {
        LoomKeptFaces.monospaced.font { NSFont.monospacedSystemFont(ofSize: size, weight: weight.native) }
    }

    static func fixedPitch(ofSize size: CGFloat) -> LoomFont? { NSFont.userFixedPitchFont(ofSize: size).map { $0 as LoomFont } }

    var pointSize: CGFloat { native.pointSize }
    var fontName: String { native.fontName }
    var familyName: String? { native.familyName }
    var ascender: CGFloat { native.ascender }
    var lineAscent: CGFloat { CTFontGetAscent(self) }
    var lineDescent: CGFloat { CTFontGetDescent(self) }
    var descender: CGFloat { native.descender }
    var leading: CGFloat { native.leading }
    var capHeight: CGFloat { native.capHeight }
    var xHeight: CGFloat { native.xHeight }
    var underlinePosition: CGFloat { native.underlinePosition }
    var underlineThickness: CGFloat { native.underlineThickness }

    var isBold: Bool { CTFontGetSymbolicTraits(self).contains(.traitBold) }
    var isItalic: Bool { CTFontGetSymbolicTraits(self).contains(.traitItalic) }
    var isMonospaced: Bool { CTFontGetSymbolicTraits(self).contains(.traitMonoSpace) }

    internal static var hasNativeBaselineReference: Bool { true }
    internal var baselineLineHeight: CGFloat { floor(lineAscent + lineDescent) }
    internal var baselineCapHeight: CGFloat { CTFontGetCapHeight(self) }
    internal var baselineReferenceFont: LoomFont? { LoomFont.systemFont(ofSize: pointSize) }
    var weight: LoomFontWeight { LoomFontWeight(rawValue: (CTFontCopyTraits(self) as? [CFString: Any])?[kCTFontWeightTrait] as? CGFloat ?? 0) }

    func italicized() -> LoomFont {
        LoomSlantedFaces.shared.slanted(self) {
            let descriptor = native.fontDescriptor
            return with(descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)), size: pointSize)
        }
    }

    func designed(_ design: String, size: CGFloat) -> LoomFont {
        guard #available(macOS 10.15, *) else { return self }
        let system: NSFontDescriptor.SystemDesign
        switch design {
        case "rounded": system = .rounded
        case "serif": system = .serif
        default: system = .monospaced
        }
        return systemDesigned(system, size: size) ?? self
    }

    @available(macOS 10.15, *)
    private func systemDesigned(_ design: NSFontDescriptor.SystemDesign, size: CGFloat) -> LoomFont? {
        guard let descriptor = native.fontDescriptor.withDesign(design) else { return nil }
        return LoomKeptFaces.designed.font { NSFont(descriptor: descriptor, size: size) }
    }

    func featured(_ features: String, size: CGFloat) -> LoomFont {
        let settings: [[NSFontDescriptor.FeatureKey: Any]] = features.split(separator: ",").map {
            [NSFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureTag as String): String($0), NSFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureValue as String): 1]
        }
        return with(native.fontDescriptor.addingAttributes([.featureSettings: settings]), size: size)
    }

    func resized(_ size: CGFloat) -> LoomFont { with(native.fontDescriptor, size: size) }

    func loomRounded(size: CGFloat) -> LoomFont? {
        if #available(macOS 10.15, *) { return systemDesigned(.rounded, size: size) }
        return nil
    }

    var native: NSFont { self as NSFont }
    func with(_ descriptor: NSFontDescriptor, size: CGFloat) -> LoomFont { NSFont(descriptor: descriptor, size: size).map { $0 as LoomFont } ?? self }
}

extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = {
        guard #available(macOS 11.0, *) else { return nil }
        return LoomSymbolCache { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    }()
}

extension LoomKeptFaces {
    func font(_ make: () -> NSFont?) -> LoomFont? {
        resolve { autoreleasepool(invoking: make).map { $0 as LoomFont } }
    }
}
#endif

#if canImport(AppKit) && canImport(CoreText)
public enum LoomTypesetter {
    public struct Lines {
        public let lines: [CTLine]
        public let width: CGFloat
        public let lineHeight: CGFloat
        public let spacing: CGFloat
        public let font: LoomFont
        public let truncated: Bool
    }

    public struct Breaker {
        public let typesetter: CTTypesetter
        public let length: Int
        public let offset: Double

        public init(_ typesetter: CTTypesetter, length: Int, offset: Double = 0) {
            self.typesetter = typesetter
            self.length = length
            self.offset = offset
        }

        public func suggestedCount(at start: Int, width: CGFloat) -> Int {
            CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
        }

        public func count(at start: Int, width: CGFloat) -> Int {
            max(1, suggestedCount(at: start, width: width))
        }

        public func clusterEnd(at start: Int, width: CGFloat) -> Int {
            start + max(1, CTTypesetterSuggestClusterBreak(typesetter, start, Double(width))) - 1
        }

        public func line(at start: Int, count: Int, offset: Double? = nil) -> CTLine {
            CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: start, length: count), offset ?? self.offset)
        }

        public func rest(at start: Int, offset: Double? = nil) -> CTLine {
            line(at: start, count: length - start, offset: offset)
        }
    }

    public enum TokenSite {
        case lastLine(start: Int, breaker: Breaker)
        case attributes(at: Int)
    }

    public struct Run: Equatable {
        public var text: String
        public var font: LoomFont?
        public var kern: CGFloat
        public var token: Bool

        public init(_ text: String, font: LoomFont? = nil, kern: CGFloat = 0, token: Bool = false) {
            self.text = text
            self.font = font
            self.kern = kern
            self.token = token
        }
    }

    public struct Text {
        public let runs: [Run]
        public let bridged: NSAttributedString

        public init(_ runs: [Run]) {
            self.runs = runs
            let storage = NSMutableAttributedString()
            for run in runs {
                var attributes: [NSAttributedString.Key: Any] = [:]
                if let font = run.font { attributes[.font] = font }
                if run.kern != 0 { attributes[.kern] = run.kern }
                if run.token { attributes[Text.tokenKey] = true }
                storage.append(NSAttributedString(string: run.text, attributes: attributes))
            }
            bridged = storage
        }

        public init(_ string: String, font: LoomFont? = nil, kern: CGFloat = 0) {
            self.init([Run(string, font: font, kern: kern)])
        }

        static let tokenKey = NSAttributedString.Key("LoomTextMeasureTruncationToken")

        public static func isToken(_ run: CTRun) -> Bool {
            (CTRunGetAttributes(run) as NSDictionary)[tokenKey.rawValue] != nil
        }

        public var length: Int { bridged.length }
        public var string: String { bridged.string }
        public var font: LoomFont? { runs.first?.font }
        public var size: CGSize { bridged.size() }
        public var line: CTLine { CTLineCreateWithAttributedString(bridged) }
        public var typesetter: CTTypesetter { CTTypesetterCreateWithAttributedString(bridged) }

        public var layoutSize: CGSize {
            let storage = NSTextStorage(attributedString: bridged)
            let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
            let manager = NSLayoutManager()
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            return manager.usedRect(for: container).size
        }

        public func containerSize(width: CGFloat) -> CGSize {
            LoomTypesetter.containerSize(bridged, width: width)
        }

        public func containerSize(in container: NSTextContainer) -> CGSize {
            LoomTypesetter.containerSize(bridged, in: container)
        }

        public func containerLayout(width: CGFloat) -> (size: CGSize, lastLine: NSRange?) {
            LoomTypesetter.containerLayout(bridged, in: NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude)))
        }

        public func lines(maxWidth: CGFloat, lineLimit: Int?, truncation: CTLineTruncationType, exact: Bool = false, endsAtHardBreak: Bool = true, token: (TokenSite) -> CTLine) -> Lines? {
            LoomTypesetter.lines(bridged, maxWidth: maxWidth, lineLimit: lineLimit, truncation: truncation, exact: exact, endsAtHardBreak: endsAtHardBreak, token: token)
        }
    }

    public static func line(_ string: String, font: LoomFont? = nil, kern: CGFloat = 0) -> CTLine {
        Text(string, font: font, kern: kern).line
    }

    public static func line(_ text: NSAttributedString) -> CTLine { CTLineCreateWithAttributedString(text) }

    public static func containerSize(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        containerSize(text, in: NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude)))
    }

    public static func containerSize(_ text: NSAttributedString, in container: NSTextContainer) -> CGSize {
        containerLayout(text, in: container).size
    }

    static func containerLayout(_ text: NSAttributedString, in container: NSTextContainer) -> (size: CGSize, lastLine: NSRange?) {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.glyphRange(forBoundingRect: CGRect(origin: .zero, size: container.size), in: container)
        let size = manager.usedRect(for: container).size
        let glyphs = manager.numberOfGlyphs
        guard glyphs > 0 else { return (size, nil) }
        var lineGlyphs = NSRange(location: 0, length: 0)
        _ = manager.lineFragmentRect(forGlyphAt: glyphs - 1, effectiveRange: &lineGlyphs)
        return (size, manager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil))
    }

    public static func truncate(_ original: CTLine, maxWidth: CGFloat, reserve: CGFloat = 0, truncation: CTLineTruncationType,
                                token: () -> CTLine, unfitted: ((CTLine) -> CTLine)? = nil) -> (line: CTLine, truncated: Bool) {
        guard lineWidth(original) >= maxWidth else { return (original, false) }
        let ellipsis = token()
        return (CTLineCreateTruncatedLine(original, Double(maxWidth - reserve), truncation, ellipsis) ?? unfitted?(ellipsis) ?? ellipsis, true)
    }

    public static func paragraphEndLine(_ text: NSAttributedString, from start: Int, maxWidth: CGFloat, truncation: CTLineTruncationType,
                                        token: () -> CTLine) -> CTLine? {
        guard truncation == .end else { return nil }
        var end = 0
        var contentsEnd = 0
        (text.string as NSString).getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
        guard contentsEnd < end, end < text.length else { return nil }
        let kept = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: contentsEnd)))
        var overflow = text.attributes(at: contentsEnd, effectiveRange: nil)
        overflow[.kern] = maxWidth
        kept.append(NSAttributedString(string: "m", attributes: overflow))
        let typesetter = CTTypesetterCreateWithAttributedString(kept)
        func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }
        let paragraph = contentsEnd > start ? width(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: contentsEnd - start))) : 0
        let ellipsis = token()
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: kept.length - start))
        return CTLineCreateTruncatedLine(line, Double(min(maxWidth, ceil(paragraph + width(ellipsis)))), truncation, ellipsis) ?? ellipsis
    }

    public static func lineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
    }

    public static func lineHeight(_ font: LoomFont) -> (height: CGFloat, spacing: CGFloat) {
        let height = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        return (height, floor(height * 0.12))
    }

    public static func lines(_ text: NSAttributedString, maxWidth: CGFloat, lineLimit: Int?, truncation: CTLineTruncationType,
                             mode: LoomTextLineMode = .standard, wrapsBeforeTruncating: Bool = false, exact: Bool = false, endsAtHardBreak: Bool = true,
                             token: (TokenSite) -> CTLine) -> Lines? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = LoomFont.attribute(text.attribute(.font, at: 0, effectiveRange: nil)) else { return nil }
        let breaker = Breaker(CTTypesetterCreateWithAttributedString(text), length: text.length, offset: 100)
        let metrics = lineHeight(font)
        let string = text.string as NSString
        let length = text.length
        var lines: [CTLine] = []
        var truncated = false
        var width: CGFloat = 0
        var index = 0

        func fitted(_ rest: CTLine, _ ellipsis: CTLine) -> CTLine? {
            guard var result = CTLineCreateTruncatedLine(rest, Double(maxWidth), truncation, ellipsis) else { return nil }
            var limit = maxWidth
            for _ in 0 ..< 4 {
                let overflow = CGFloat(CTLineGetTypographicBounds(result, nil, nil, nil)) - maxWidth
                guard overflow > 0, limit - overflow > 1, let narrower = CTLineCreateTruncatedLine(rest, Double(limit - overflow), truncation, ellipsis) else { break }
                limit -= overflow
                result = narrower
            }
            return result
        }

        while index < length {
            let line: CTLine
            if mode == .singleLine {
                let original = breaker.rest(at: 0, offset: 0)
                truncated = lineWidth(original) > maxWidth
                if truncated {
                    let ellipsis = token(.attributes(at: 0))
                    line = CTLineCreateTruncatedLine(original, Double(maxWidth), truncation, ellipsis) ?? ellipsis
                } else {
                    line = original
                }
                index = length
            } else if mode == .compact {
                let count = breaker.suggestedCount(at: index, width: maxWidth)
                guard count > 0 else { break }
                if lines.count + 1 == lineLimit, index + count < length {
                    let rest = breaker.rest(at: index)
                    guard let result = fitted(rest, token(.attributes(at: index + count - 1))) else { return nil }
                    line = result
                    truncated = true
                    index = length
                } else {
                    line = breaker.line(at: index, count: count)
                    index += count
                }
            } else if !wrapsBeforeTruncating, lines.count + 1 == lineLimit {
                let start = index
                func ellipsis() -> CTLine { token(.lastLine(start: start, breaker: breaker)) }
                if endsAtHardBreak, let cut = paragraphEndLine(text, from: start, maxWidth: maxWidth, truncation: truncation, token: ellipsis) {
                    line = cut
                    truncated = true
                } else {
                    let result = truncate(breaker.rest(at: start, offset: 0), maxWidth: maxWidth, truncation: truncation, token: ellipsis)
                    line = result.line
                    truncated = result.truncated
                }
                index = length
            } else {
                let suggested = breaker.suggestedCount(at: index, width: maxWidth)
                let count = suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: index).length
                if wrapsBeforeTruncating, lines.count + 1 == lineLimit, index + count < length {
                    let rest = breaker.rest(at: index)
                    guard let result = fitted(rest, token(.attributes(at: index + count - 1))) else { return nil }
                    line = result
                    truncated = true
                    index = length
                } else {
                    line = breaker.line(at: index, count: count)
                    index += count
                }
            }
            width = max(width, exact ? lineWidth(line) : ceil(lineWidth(line)))
            lines.append(line)
        }
        guard !lines.isEmpty else { return nil }
        return Lines(lines: lines, width: width, lineHeight: metrics.height, spacing: metrics.spacing, font: font, truncated: truncated)
    }
}
#endif
