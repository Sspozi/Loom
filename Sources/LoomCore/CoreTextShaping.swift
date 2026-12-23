#if canImport(AppKit) && canImport(CoreText)
import CoreText
import Foundation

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
            let range = CTRunGetStringRange(run)
            var extent: LoomLineExtent?
            if CTRunGetGlyphCount(run) > 0 {
                var origin = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &origin)
                let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                extent = LoomLineExtent(minX: origin.x, maxX: origin.x + width)
            }
            return LoomLineRun(range: NSRange(location: range.location, length: range.length), extent: extent,
                               isRightToLeft: CTRunGetStatus(run).contains(.rightToLeft),
                               isToken: (CTRunGetAttributes(run) as NSDictionary)[Self.tokenKey.rawValue as NSString] != nil)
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
            guard range.location + range.length == index, previous.placesGlyphsPlainly, !previous.kernsLastGlyph else { return nil }
        }
        var first: CFIndex = 0
        CTRunGetStringIndices(run, CFRange(location: 0, length: 1), &first)
        guard first == index else { return nil }
        var position = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
        return position.x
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

    var kernsLastGlyph: Bool {
        let attributes = CTRunGetAttributes(self) as NSDictionary
        guard attributes[kCTKernAttributeName] == nil, attributes[kCTTrackingAttributeName] == nil, let font else { return true }
        let last = CFRange(location: CTRunGetGlyphCount(self) - 1, length: 1)
        var glyph = CGGlyph()
        var advance = CGSize.zero, nominal = CGSize.zero
        CTRunGetGlyphs(self, last, &glyph)
        CTRunGetAdvances(self, last, &advance)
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

    package func clusters(in text: NSString) -> [LoomLineCluster] {
        var result: [LoomLineCluster] = []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let glyphs = CFRange(location: 0, length: 0)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, glyphs, &indices)
            CTRunGetPositions(run, glyphs, &positions)
            CTRunGetAdvances(run, glyphs, &advances)
            for cluster in LoomGlyphGroups(indices, in: text) {
                result.append(LoomLineCluster(location: cluster.location, extent: LoomLineExtent(of: cluster.glyphs, positions: positions, advances: advances)))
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

    package func bounds(of glyph: CGGlyph) -> CGRect {
        var glyph = glyph
        var bounds = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(self, .default, &glyph, &bounds, 1)
        return bounds
    }
}

extension CTRun: LoomGlyphRun {
    package var glyphCount: Int { CTRunGetGlyphCount(self) }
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
                    guard following == next + 1, isPlainEdge(next),
                          let offset = caret(after: previous, of: index == 0 ? previousRun : run, before: glyph, of: run) else { return nil }
                    if next == second {
                        offsets.end = offset
                        next = unitsEnd
                        break
                    }
                    offsets.start = offset
                }
                guard isCharacter(from: next, to: following, startsRun: index == 0) else { return nil }
                previous = glyph
                next = following
                pen += glyph.advance
            }
            previousRun = run
        }
        if second == end, next == end, endsWithSpaceAfterWord, let previousRun,
           let natural = natural(previous, of: previousRun), natural.kern == 0, natural.advance == previous.advance { offsets.end = pen }
        guard let start = offsets.start, let end = offsets.end else { return nil }
        return (start, end)
    }

    private func caret(after previous: Glyph, of previousRun: CTRun?, before glyph: Glyph, of run: CTRun) -> CGFloat? {
        guard let previousRun else { return glyph.pen }
        guard let before = natural(previous, of: previousRun) else { return nil }
        if before.kern == 0 { return before.advance == previous.advance ? glyph.pen : nil }
        guard before.advance + before.kern == previous.advance, previous.advance - before.kern == before.advance,
              glyph.advance > 0, let after = natural(glyph, of: run), after.advance > 0, after.advance + after.kern == glyph.advance,
              GlyphCarets.centersCaretsInKerning else { return nil }
        return (previous.pen + before.advance + glyph.pen) / 2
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

    private var endsWithSpaceAfterWord: Bool {
        end - start > 1 && text.character(at: end - 1) == 0x20 && text.character(at: end - 2) != 0x20 && isPlain(end - 2)
            && (end == text.length || isPlain(end) || startsVisibleCharacter(end))
    }

    private func isCharacter(from start: Int, to end: Int, startsRun: Bool) -> Bool {
        if end == start + 1, !startsRun || (isPlain(start) && (start == 0 || isPlain(start - 1))) { return true }
        let character = text.rangeOfComposedCharacterSequence(at: start)
        return character.location == start && (end == start + 1 || end == NSMaxRange(character))
    }

    private func isPlainEdge(_ index: Int) -> Bool {
        isPlain(index) && (index == start || isPlain(index - 1)) && (index + 1 == end || isPlain(index + 1) || startsVisibleCharacter(index + 1))
    }

    private func startsVisibleCharacter(_ index: Int) -> Bool {
        let unit = text.character(at: index)
        guard Unicode.Scalar(unit).map({ !CharacterSet.controlCharacters.contains($0) }) ?? (0xD83C...0xD83E).contains(unit) else { return false }
        return text.rangeOfComposedCharacterSequence(at: index).location == index
    }

    private func isPlain(_ index: Int) -> Bool {
        switch text.character(at: index) {
        case 0x20...0x7E, 0xA0...0xAC, 0xAE...0x2FF, 0x400...0x481, 0x2010...0x2027: return true
        default: return false
        }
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
