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
extension LoomTypesetter {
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
                let count = lineBreakLength(suggested, in: string, at: index)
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

public typealias LoomShapedLine = CTLine
public typealias LoomLineTruncation = CTLineTruncationType

extension LoomFont {
    package func glyph(for units: [UInt16]) -> CGGlyph? {
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(self, units, &glyphs, units.count), let glyph = glyphs.first, glyph != 0 else { return nil }
        return glyph
    }

    package func advance(of glyph: CGGlyph) -> CGFloat {
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(self, .horizontal, [glyph], &advance, 1)
        return advance.width
    }

    package func substitute(for text: String) -> LoomFont {
        CTFontCreateForString(self, text as CFString, CFRange(location: 0, length: text.utf16.count))
    }

    package func scaled(by factor: CGFloat) -> LoomFont {
        CTFontCreateCopyWithAttributes(self, CTFontGetSize(self) * factor, nil, nil)
    }

    package func draw(_ glyph: CGGlyph, at point: CGPoint, in context: CGContext) {
        CTFontDrawGlyphs(self, [glyph], [point], 1, context)
    }

    package func outline(of glyph: CGGlyph) -> CGPath? { CTFontCreatePathForGlyph(self, glyph, nil) }
}

extension CTLine: LoomLineGeometry, LoomFlowLine {
    private var runs: [CTRun] { CTLineGetGlyphRuns(self) as! [CTRun] }

    public var flowWidth: CGFloat { LoomTypesetter.lineWidth(self) }
    public var flowsRightToLeft: Bool { containsRightToLeft }

    package var characterRange: NSRange {
        let range = CTLineGetStringRange(self)
        return NSRange(location: range.location, length: range.length)
    }

    package var metrics: LoomLineMetrics {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(self, &ascent, &descent, &leading)
        return LoomLineMetrics(width: CGFloat(width), trailingWhitespace: CGFloat(CTLineGetTrailingWhitespaceWidth(self)),
                               ascent: ascent, descent: descent, leading: leading)
    }

    package var startsRightToLeft: Bool {
        runs.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
    }

    package var containsRightToLeft: Bool {
        runs.contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    package static let tokenKey = NSAttributedString.Key("LoomTruncationToken")

    package var mixesDirections: Bool {
        let runs = CTLineGetGlyphRuns(self)
        guard CFArrayGetCount(runs) > 1, let runs = runs as? [CTRun], let first = runs.first else { return false }
        let direction = CTRunGetStatus(first).contains(.rightToLeft)
        return runs.dropFirst().contains { CTRunGetStatus($0).contains(.rightToLeft) != direction }
    }

    package var runsLeftToRight: Bool {
        !runs.contains { !CTRunGetStatus($0).isDisjoint(with: [.rightToLeft, .nonMonotonic]) }
    }

    package var glyphCount: Int { CTLineGetGlyphCount(self) }

    package var directionRuns: [LoomLineRun] {
        runs.map { run in
            LoomLineRun(range: run.characterRange, extent: run.extent(of: 0..<run.glyphCount), isRightToLeft: run.isRightToLeft, isToken: run.isToken)
        }
    }

    package func directionRuns(splitAt borders: [Int]) -> [LoomLineRun] {
        runs.flatMap { run in
            let units = run.characterRange
            let cuts = borders.compactMap { border in run.glyph(startingAt: border).map { (unit: border, glyph: $0) } }
            return zip([(unit: units.location, glyph: 0)] + cuts, cuts + [(unit: NSMaxRange(units), glyph: run.glyphCount)]).map { start, end in
                LoomLineRun(range: NSRange(location: start.unit, length: end.unit - start.unit), extent: run.extent(of: start.glyph..<end.glyph),
                            isRightToLeft: run.isRightToLeft, isToken: run.isToken)
            }
        }
    }

    package func keepsGlyphs(recoloredAt borders: [Int], in text: NSString) -> Bool {
        let units = characterRange, inside = borders.filter { NSLocationInRange($0, units) }
        guard !inside.isEmpty else { return true }
        if units.location > 0 {
            let before = text.character(at: units.location - 1)
            guard before == 0x20 || before == 0x0A || before >= 0x3000 else { return false }
        }
        return runs.allSatisfy { run in
            let units = run.characterRange
            return inside.allSatisfy { $0 <= units.location || $0 >= NSMaxRange(units) || run.glyph(startingAt: $0) != nil } || run.isToken
        }
    }

    package var contextColorStart: Int? {
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if attributes.object(forKey: kCTForegroundColorFromContextAttributeName) != nil { return CTRunGetStringRange(run).location }
        }
        return nil
    }

    package func caret(at index: Int) -> LoomLineCaret {
        var secondary: CGFloat = 0
        let primary = CTLineGetOffsetForStringIndex(self, index, &secondary)
        return LoomLineCaret(primary: primary, secondary: secondary)
    }

    package func runEdge(at index: Int) -> CGFloat? {
        let runs = CTLineGetGlyphRuns(self) as NSArray
        var low = 0, high = runs.count
        while low < high {
            let middle = (low + high) / 2
            if CTRunGetStringRange(runs[middle] as! CTRun).location < index { low = middle + 1 } else { high = middle }
        }
        guard low < runs.count else { return nil }
        let run = runs[low] as! CTRun
        guard CTRunGetStringRange(run).location == index, run.placesGlyphsPlainly else { return nil }
        if low > 0 {
            let previous = runs[low - 1] as! CTRun
            let range = CTRunGetStringRange(previous)
            guard range.location + range.length == index, previous.placesGlyphsPlainly, !previous.kerns(CTRunGetGlyphCount(previous) - 1) else { return nil }
        }
        var first: CFIndex = 0
        CTRunGetStringIndices(run, CFRange(location: 0, length: 1), &first)
        guard first == index else { return nil }
        var position = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
        return position.x
    }

    package func edge(insideRunAt index: Int) -> CGFloat? {
        for run in runs {
            guard let glyph = run.glyph(startingAt: index), glyph > 0 else { continue }
            return run.kerns(glyph - 1) ? nil : run.extent(of: glyph..<glyph + 1)?.minX
        }
        return nil
    }

    package func character(at point: CGPoint) -> Int {
        CTLineGetStringIndexForPosition(self, point)
    }

    package func pen(flush: CGFloat, width: CGFloat) -> CGFloat {
        CGFloat(CTLineGetPenOffsetForFlush(self, flush, Double(width)))
    }

    package func glyphExtent(of range: NSRange) -> LoomLineExtent? { glyphExtents(of: [range])[0] }

    package func glyphExtents(of ranges: [NSRange]) -> [LoomLineExtent?] {
        var extents = [LoomLineExtent?](repeating: nil, count: ranges.count)
        for run in runs {
            let runRange = CTRunGetStringRange(run)
            let count = CTRunGetGlyphCount(run)
            let touched = ranges.indices.filter { runRange.location < NSMaxRange(ranges[$0]) && runRange.location + runRange.length > ranges[$0].location }
            guard count > 0, !touched.isEmpty else { continue }
            let glyphs = CFRange(location: 0, length: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, glyphs, &indices)
            CTRunGetPositions(run, glyphs, &positions)
            CTRunGetAdvances(run, glyphs, &advances)
            for index in touched {
                for glyph in 0 ..< count where NSLocationInRange(indices[glyph], ranges[index]) {
                    let left = positions[glyph].x
                    let part = LoomLineExtent(minX: left, maxX: left + advances[glyph].width)
                    extents[index] = extents[index].map { $0.union(part) } ?? part
                }
            }
        }
        return extents
    }
}

private extension CTRun {
    var placesGlyphsPlainly: Bool {
        guard CTRunGetGlyphCount(self) > 0, CTRunGetStatus(self).isEmpty else { return false }
        return (CTRunGetAttributes(self) as NSDictionary)[CTLine.tokenKey.rawValue] == nil
    }

    func kerns(_ index: Int) -> Bool {
        let attributes = CTRunGetAttributes(self) as NSDictionary
        guard attributes[kCTKernAttributeName] == nil, attributes[kCTTrackingAttributeName] == nil, let font else { return true }
        let place = CFRange(location: index, length: 1)
        var glyph = CGGlyph()
        var advance = CGSize.zero, nominal = CGSize.zero
        CTRunGetGlyphs(self, place, &glyph)
        CTRunGetAdvances(self, place, &advance)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &nominal, 1)
        return abs(advance.width - nominal.width) > 0.0001
    }
}

extension CTLine {
    package func draw(in context: CGContext, at origin: CGPoint) {
        context.textPosition = origin
        CTLineDraw(self, context)
    }

    package func offsets(of range: NSRange, in text: NSString) -> (start: CGFloat, end: CGFloat) {
        GlyphCarets(self, text: text).offsets(from: range.location, to: NSMaxRange(range))
            ?? (caret(at: range.location).primary, caret(at: NSMaxRange(range)).primary)
    }

    package func leftToRightSpan(of range: NSRange, in text: NSString) -> ClosedRange<CGFloat>? {
        GlyphCarets(self, text: text).offsets(from: range.location, to: NSMaxRange(range), onlyLeftToRight: true)
            .map { min($0.start, $0.end)...max($0.start, $0.end) }
    }

    package func draw(in context: CGContext, at origin: CGPoint, ink: (NSDictionary) -> CGColor) {
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        for run in runs {
            guard let font = run.font else {
                run.draw(in: context, at: origin)
                continue
            }
            let count = run.glyphCount, fill = ink(run.attributes)
            guard count > 0, fill.alpha > 0 else { continue }
            if glyphs.count < count {
                glyphs = [CGGlyph](repeating: 0, count: count)
                positions = [CGPoint](repeating: .zero, count: count)
            }
            run.read(&glyphs, &positions)
            context.textPosition = origin
            context.setFillColor(fill)
            CTFontDrawGlyphs(font, glyphs, positions, count, context)
        }
    }

    package var typographicBounds: CGRect { CTLineGetBoundsWithOptions(self, []) }
    package var glyphPathBounds: CGRect { CTLineGetBoundsWithOptions(self, .useGlyphPathBounds) }
    package var imageBounds: CGRect { CTLineGetImageBounds(self, nil) }

    package func outlines(_ visit: (_ glyph: CGPath, _ position: CGPoint) -> Void) {
        for run in runs {
            guard let font = run.font else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: run.glyphCount)
            var positions = [CGPoint](repeating: .zero, count: run.glyphCount)
            run.read(&glyphs, &positions)
            for (glyph, position) in zip(glyphs, positions) {
                if let path = CTFontCreatePathForGlyph(font, glyph, nil) { visit(path, position) }
            }
        }
    }

    package func clusters(in text: NSString) -> [LoomLineCluster] {
        var result: [LoomLineCluster] = []
        for run in runs {
            let glyphs = run.glyphs
            for cluster in LoomGlyphGroups(glyphs.map(\.index), in: text) {
                result.append(LoomLineCluster(location: cluster.location, extent: LoomLineExtent(of: glyphs[cluster.glyphs])))
            }
        }
        return result
    }
}

extension LoomTypesetter.Breaker: LoomLineBreaking, LoomFlowBreaking {
    public func line(at start: Int, count: Int) -> CTLine { line(at: start, count: count, offset: nil) }
    public func rest(at start: Int) -> CTLine { rest(at: start, offset: nil) }

    public func truncated(_ line: CTLine, maxWidth: CGFloat, reserve: CGFloat, truncation: CTLineTruncationType,
                          token: () -> CTLine) -> (line: CTLine, truncated: Bool) {
        LoomTypesetter.truncate(line, maxWidth: maxWidth, reserve: reserve, truncation: truncation, token: token)
    }
}

extension CTLine {
    package var glyphRuns: [CTRun] { runs }
}

extension CTFont {
    package var hasColorGlyphs: Bool { CTFontGetSymbolicTraits(self).contains(.traitColorGlyphs) }
    package var postScriptName: String { CTFontCopyPostScriptName(self) as String }

    package func bounds(of glyph: CGGlyph) -> CGRect {
        var glyph = glyph
        var bounds = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(self, .default, &glyph, &bounds, 1)
        return bounds
    }
}

extension CTRun: LoomGlyphRun, LoomClusteredRun {
    package var characterRange: NSRange {
        let range = CTRunGetStringRange(self)
        return NSRange(location: range.location, length: range.length)
    }

    package var stringIndices: [Int] {
        var indices = [CFIndex](repeating: 0, count: glyphCount)
        CTRunGetStringIndices(self, CFRange(location: 0, length: 0), &indices)
        return indices
    }

    package func imageBounds(of glyphs: Range<Int>, in context: CGContext) -> CGRect {
        CTRunGetImageBounds(self, context, CFRange(location: glyphs.lowerBound, length: glyphs.count))
    }

    package var glyphCount: Int { CTRunGetGlyphCount(self) }

    func extent(of glyphs: Range<Int>) -> LoomLineExtent? {
        guard !glyphs.isEmpty else { return nil }
        var origin = CGPoint.zero
        CTRunGetPositions(self, CFRange(location: glyphs.lowerBound, length: 1), &origin)
        let width = CGFloat(CTRunGetTypographicBounds(self, CFRange(location: glyphs.lowerBound, length: glyphs.count), nil, nil, nil))
        return LoomLineExtent(minX: origin.x, maxX: origin.x + width)
    }

    func glyph(startingAt index: Int) -> Int? {
        let count = glyphCount, units = CTRunGetStringRange(self), offset = index - units.location
        guard offset > 0, offset < units.length, CTRunGetStatus(self).isEmpty, !isToken else { return nil }
        if offset < count {
            var around: [CFIndex] = [0, 0]
            CTRunGetStringIndices(self, CFRange(location: offset - 1, length: 2), &around)
            if around[0] < index, around[1] == index { return offset }
        }
        return stringIndices.firstIndex(of: index)
    }

    package func parts(of colors: [(range: NSRange, color: CGColor)]) -> [(run: CTRun, glyphs: Range<Int>, color: CGColor?)] {
        guard !colors.isEmpty, !isToken else { return glyphCount > 0 ? [(self, 0..<glyphCount, nil)] : [] }
        let units = characterRange
        var parts: [(run: CTRun, glyphs: Range<Int>, color: CGColor?)] = []
        var start = 0
        for (range, color) in colors where range.location < NSMaxRange(units) && NSMaxRange(range) > units.location {
            let end = NSMaxRange(range) < NSMaxRange(units) ? glyph(startingAt: NSMaxRange(range)) ?? start : glyphCount
            if start < end { parts.append((self, start..<end, color)) }
            start = end
        }
        return parts
    }

    package var isRightToLeft: Bool { CTRunGetStatus(self).contains(.rightToLeft) }
    package var isToken: Bool { attributes[CTLine.tokenKey.rawValue as NSString] != nil }
    package var attributes: NSDictionary { CTRunGetAttributes(self) as NSDictionary }
    package var imageBounds: CGRect { CTRunGetImageBounds(self, nil, CFRange(location: 0, length: 0)) }
    package var hasColorGlyphs: Bool { font?.hasColorGlyphs ?? false }

    package var font: CTFont? {
        guard let font = attributes[kCTFontAttributeName], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() else { return nil }
        return (font as! CTFont)
    }

    package func read(_ glyphs: inout [CGGlyph], _ positions: inout [CGPoint]) {
        let all = CFRange(location: 0, length: 0)
        CTRunGetGlyphs(self, all, &glyphs)
        CTRunGetPositions(self, all, &positions)
    }

    package func ink(of parts: [Range<Int>]) -> CGRect {
        var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
        var positions = [CGPoint](repeating: .zero, count: glyphCount)
        read(&glyphs, &positions)
        let font = font
        return parts.joined().reduce(.null) { ink, glyph in
            let bounds = font.map { $0.bounds(of: glyphs[glyph]).offsetBy(dx: positions[glyph].x, dy: positions[glyph].y) }
                ?? CTRunGetImageBounds(self, nil, CFRange(location: glyph, length: 1))
            return bounds.isEmpty ? ink : ink.union(bounds)
        }
    }

    package var drifts: Bool {
        var advances = [CGSize](repeating: .zero, count: glyphCount)
        guard !advances.isEmpty else { return false }
        CTRunGetAdvances(self, CFRange(location: 0, length: 0), &advances)
        return abs(advances.reduce(0) { $0 + $1.height }) > 0.001
    }

    package var glyphs: [LoomRunGlyph] {
        let count = CTRunGetGlyphCount(self)
        guard count > 0 else { return [] }
        let all = CFRange(location: 0, length: 0)
        var indices = [CFIndex](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetStringIndices(self, all, &indices)
        CTRunGetPositions(self, all, &positions)
        CTRunGetAdvances(self, all, &advances)
        return (0 ..< count).map { LoomRunGlyph(index: indices[$0], x: positions[$0].x, advance: advances[$0].width) }
    }

    package func draw(in context: CGContext, at baseline: CGPoint, glyphs: Range<Int>? = nil) {
        context.textPosition = baseline
        CTRunDraw(self, context, CFRange(location: glyphs?.lowerBound ?? 0, length: glyphs?.count ?? 0))
    }
}

struct GlyphCarets {
    private struct Glyph {
        var index = 0
        var pen: CGFloat = 0
        var advance: CGFloat = 0
    }

    private let text: NSString
    private let runs: [CTRun]
    private let start: Int
    private let end: Int

    init(_ line: CTLine, text: NSString) {
        let units = CTLineGetStringRange(line)
        self.text = text
        runs = CTLineGetGlyphRuns(line) as! [CTRun]
        start = units.location
        end = units.location + units.length
    }

    func offsets(from first: Int, to second: Int, onlyLeftToRight: Bool = false) -> (start: CGFloat, end: CGFloat)? {
        guard start >= 0, first >= start, first < second, second <= end, end <= text.length else { return nil }
        if second < end, isBehindEllipsis(first) { return (0, 0) }
        var advances = [CGSize](repeating: .zero, count: end - start)
        var indices = [CFIndex](repeating: 0, count: end - start)
        var offsets: (start: CGFloat?, end: CGFloat?) = (nil, nil)
        var previousRun: CTRun?
        var previous = Glyph()
        var pen: CGFloat = 0
        var next = start
        for run in runs {
            let count = CTRunGetGlyphCount(run), glyphs = CFRange(location: 0, length: count)
            let units = CTRunGetStringRange(run), unitsEnd = units.location + units.length
            guard count > 0, count <= advances.count, units.location >= next else { return nil }
            let isForward = CTRunGetStatus(run).isEmpty
            guard isForward || !onlyLeftToRight else { return nil }
            if isForward { CTRunGetAdvances(run, glyphs, &advances) } else { CTRunGetBaseAdvancesAndOrigins(run, glyphs, &advances, nil) }
            guard advances[..<count].allSatisfy({ $0.width >= 0 }), isWidth(of: run, advances[..<count]) else { return nil }
            guard offsets.end == nil else {
                CTRunGetStringIndices(run, CFRange(location: 0, length: 1), &indices)
                guard !isForward || indices[0] == units.location else { return nil }
                continue
            }
            var origin = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &origin)
            guard isForward, abs(origin.x - pen) < 0.001 else { return nil }
            CTRunGetStringIndices(run, glyphs, &indices)
            for index in 0..<count {
                guard next < end, next < unitsEnd, indices[index] == next else { return nil }
                let glyph = Glyph(index: index, pen: pen, advance: advances[index].width)
                let following = index + 1 < count ? indices[index + 1] : unitsEnd
                if next == first || next == second {
                    guard following == next + 1, LoomGlyphCaretRules.isPlainEdge(in: text, at: next, start: start, end: end),
                          let offset = caret(after: previous, of: index == 0 ? previousRun : run, before: glyph, of: run) else { return nil }
                    if next == second {
                        offsets.end = offset
                        next = unitsEnd
                        break
                    }
                    offsets.start = offset
                }
                guard LoomGlyphCaretRules.isCharacter(in: text, from: next, to: following, startsRun: index == 0) else { return nil }
                previous = glyph
                next = following
                pen += glyph.advance
            }
            previousRun = run
        }
        if second == end, next == end, LoomGlyphCaretRules.endsWithSpaceAfterWord(in: text, start: start, end: end), let previousRun,
           let natural = natural(previous, of: previousRun), natural.kern == 0, natural.advance == previous.advance { offsets.end = pen }
        guard let start = offsets.start, let end = offsets.end else { return nil }
        return (start, end)
    }

    private func caret(after previous: Glyph, of previousRun: CTRun?, before glyph: Glyph, of run: CTRun) -> CGFloat? {
        guard let previousRun else { return glyph.pen }
        guard let before = natural(previous, of: previousRun) else { return nil }
        let after = before.kern != 0 && before.advance + before.kern == previous.advance && previous.advance - before.kern == before.advance && glyph.advance > 0
            ? natural(glyph, of: run)
            : nil
        return LoomGlyphCaretRules.kernedCaretOffset(
            previousPen: previous.pen,
            previousAdvance: previous.advance,
            beforeAdvance: before.advance,
            beforeKern: before.kern,
            glyphPen: glyph.pen,
            glyphAdvance: glyph.advance,
            afterAdvance: after?.advance,
            afterKern: after?.kern,
            centersInKerning: GlyphCarets.centersCaretsInKerning
        )
    }

    private func natural(_ glyph: Glyph, of run: CTRun) -> (advance: CGFloat, kern: CGFloat)? {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard attributes[GlyphCarets.trackingName] == nil,
              let font = attributes[GlyphCarets.fontName] as AnyObject?, CFGetTypeID(font) == CTFontGetTypeID() else { return nil }
        let kern = attributes[GlyphCarets.kernName] as? CGFloat ?? 0
        guard kern == 0 || attributes[GlyphCarets.delegateName] == nil else { return nil }
        var name: CGGlyph = 0
        var advance = CGSize.zero
        CTRunGetGlyphs(run, CFRange(location: glyph.index, length: 1), &name)
        CTFontGetAdvancesForGlyphs(font as! CTFont, .horizontal, &name, &advance, 1)
        return (advance.width, kern)
    }

    private func isWidth(of run: CTRun, _ advances: ArraySlice<CGSize>) -> Bool {
        let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
        return abs(advances.reduce(0) { $0 + $1.width } - width) < 0.001
    }

    private func isBehindEllipsis(_ index: Int) -> Bool {
        guard let ellipsis = runs.last else { return false }
        let hidden = CTRunGetStringRange(ellipsis)
        return index > hidden.location && hidden.location + hidden.length >= end && CTRunGetGlyphCount(ellipsis) == 1 && CTRunGetStatus(ellipsis).isEmpty
            && (CTRunGetAttributes(ellipsis) as NSDictionary)[GlyphCarets.ellipsisName] != nil
            && runs.dropLast().allSatisfy { CTRunGetStringRange($0).location + CTRunGetStringRange($0).length <= hidden.location }
    }

    private static let ellipsisName = CTLine.tokenKey.rawValue as NSString
    private static let fontName = kCTFontAttributeName as NSString
    private static let trackingName = kCTTrackingAttributeName as NSString
    private static let delegateName = kCTRunDelegateAttributeName as NSString
    private static let kernName = kCTKernAttributeName as NSString

    private static let centersCaretsInKerning: Bool = {
        let font = LoomFont.systemFont(ofSize: 16)
        let plain = LoomTypesetter.line("oo", font: font), kerned = LoomTypesetter.line("oo", font: font, kern: 8)
        return CTLineGetOffsetForStringIndex(kerned, 1, nil) == CTLineGetOffsetForStringIndex(plain, 1, nil) + 4
    }()
}
#endif
