import Foundation
import LoomCore

struct TextInk: Equatable {
    let ref: ColorRef?
    let fallback: String
}

final class TextBox {
    private static let serialLock = NSLock()
    private static var nextSerial: UInt64 = 0
    let serial: UInt64 = {
        TextBox.serialLock.lock()
        defer { TextBox.serialLock.unlock() }
        TextBox.nextSerial &+= 1
        return TextBox.nextSerial
    }()
    let key: TextKey
    let checksHostRegistration: Bool
    let width: CGFloat
    let lines: [LoomShapedLine]
    let origins: [CGPoint]
    let size: CGSize
    var links: [(range: NSRange, target: String)] = []
    var actions: [LoomHostTextAction] = []
    var backgrounds: [LoomSpanBackground<CGColor>] = []
    var string: NSString = ""
    var lineHeight: CGFloat = 0
    var spoilers: [NSRange] = []
    var emojis: [(range: NSRange, id: String)] = []
    var images: [(range: NSRange, image: CGImage)] = []
    var imageScale: CGFloat = 2
    var inks: [TextInk] = []
    var backgroundInks: [ColorRef] = []
    var imageNames: [String] = []
    var paletteIdentity = 0
    var inkColors: [CGColor]?
    var inkRanges: [(range: NSRange, ink: Int)] = []
    var inkBorders: [Int] { inkRanges.dropFirst().map(\.range.location) }
    var colorRanges: [(range: NSRange, color: CGColor)] {
        guard let inkColors else { return [] }
        return inkRanges.map { ($0.range, inkColors[$0.ink]) }
    }
    var inkVersion = 0
    var hasStrike = false
    var legacyStrikes: [LoomLegacyStrike] = []
    var hiddenBackground = false
    var hostSpans: LoomParsedSpans?
    var quotes: [TextQuote] = []
    var backgroundFills: [(rect: CGRect, color: CGColor)] = []
    var fills: [(rect: CGRect, color: CGColor)] = []
    var hostLineFills: [[(rect: CGRect, color: CGColor)]] = []
    var hostContentFilter: LoomHostTextContentFilter?
    var hostSpoilerRects: [CGRect]?
    var hostSpoilerReveal: (() -> Void)?
    var hostSpoilerColor: CGColor?
    var hostSpoilerMaskBounds: CGRect?
    var hostEmojiRects: [CGRect]?
    var hostInlineMediaTint: CGColor?
    var nativeParagraph: LoomTextKitParagraph?
    var hostDecoration: LoomHostTextDecoration?
    var hostSelectionGeometry: LoomHostTextDecoration.SelectionGeometry?
    var selectionGeometry: LoomHostTextDecoration.SelectionGeometry? { hostDecoration?.selectionGeometry ?? hostSelectionGeometry }
    var usesRectangularSelection = false
    var rastersOnMain: Bool { hostDecoration != nil }

    var themed: Bool { !inks.isEmpty || !backgroundInks.isEmpty || !imageNames.isEmpty || hiddenBackground || !quotes.isEmpty }

    var recolorable: Bool { ((!hasStrike && !usesNativeFont) || inks.isEmpty) && !hiddenBackground && quotes.isEmpty }

    var usedInks: [Int] = []
    var drawnColors: [CGColor?] = []
    var truncationInk: ColorRef?

    var ownsEveryColor: Bool { !inks.isEmpty && emojis.isEmpty && images.isEmpty && quotes.isEmpty && legacyStrikes.isEmpty && key.host == nil }

    private func colors(_ theme: LoomTheme) -> [CGColor?] {
        usedInks.map { theme.color(inks[$0].ref, default: inks[$0].fallback) } + backgroundInks.map { theme.colorOrNil($0) }
    }

    func noteColors(_ text: LoomCoreTextBackend.Label, _ theme: LoomTheme) {
        guard !inks.isEmpty || !backgroundInks.isEmpty else { return }
        var used = Set<Int>()
        if !inks.isEmpty {
            text.collectInks(&used, limit: inks.count)
            if truncated { used.formUnion(inks.indices) }
        }
        usedInks = used.sorted()
        drawnColors = colors(theme)
        truncationInk = key.font.style.flatMap(theme.nativeRichTruncationInk)
    }

    func copyColors(from source: TextBox, theme: LoomTheme) {
        guard !inks.isEmpty || !backgroundInks.isEmpty else { return }
        usedInks = truncated && !inks.isEmpty ? Array(inks.indices) : source.usedInks
        drawnColors = colors(theme)
        truncationInk = key.font.style.flatMap(theme.nativeRichTruncationInk)
    }

    func keepsColors(_ theme: LoomTheme) -> Bool {
        imageNames.isEmpty && quotes.isEmpty && !drawnColors.isEmpty && colors(theme) == drawnColors
            && (!truncated || key.font.style.flatMap(theme.nativeRichTruncationInk) == truncationInk)
    }

    func recolor(_ theme: LoomTheme) {
        guard paletteIdentity != theme.identity else { return }
        paletteIdentity = theme.identity
        guard themed else { return }
        if !inks.isEmpty { inkColors = inks.map { theme.color($0.ref, default: $0.fallback) } }
        if !backgroundInks.isEmpty {
            for i in 0..<min(backgrounds.count, backgroundInks.count) {
                backgrounds[i].color = theme.colorOrNil(backgroundInks[i]) ?? backgrounds[i].color
            }
        }
        if !imageNames.isEmpty {
            for i in 0..<min(images.count, imageNames.count) {
                if let image = theme.images?(imageNames[i]) { images[i].image = image }
            }
        }
        drawnColors = colors(theme)
        inkVersion &+= 1
        inkResolved = false
    }

    func highlighted(_ key: TextKey, _ text: LoomRichText, font: LoomFont, theme: LoomTheme) -> TextBox? {
        guard string.isEqual(to: text.string) else { return nil }
        let box = TextBox(key: key, width: width, lines: lines, origins: origins, size: size), runs = text.runs
        if runs.contains(where: { $0.color != nil }) {
            for run in runs {
                let ink = TextSystem.ink(run.color ?? key.ink, "text", &box.inks), last = box.inkRanges.count - 1
                if last >= 0, box.inkRanges[last].ink == ink { box.inkRanges[last].range.length += run.length } else { box.inkRanges.append((run.range, ink)) }
            }
            guard lines.allSatisfy({ $0.keepsGlyphs(recoloredAt: box.inkBorders, in: string) }) else { return nil }
            if truncated { _ = TextSystem.ink(key.ink, "text", &box.inks) }
            box.usedInks = Array(box.inks.indices)
        }
        for run in runs {
            guard let ink = run.background else { continue }
            guard let color = theme.colorOrNil(ink), color.alpha > 0 else { return nil }
            box.backgrounds.append(LoomSpanBackground(run, range: run.range, color: color, ascent: font.lineAscent, descent: font.lineDescent))
            box.backgroundInks.append(ink)
        }
        box.string = string
        box.lineHeight = lineHeight
        box.wrapped = wrapped
        box.truncated = truncated
        box.truncationSource = truncationSource
        box.truncationInk = key.font.style.flatMap(theme.nativeRichTruncationInk)
        box.recolor(theme)
        return box.inkColors?.contains { $0.alpha == 0 } == true ? nil : box
    }

    enum SpoilerMode {
        case hidden
        case shown
        case only
    }
    var wrapped = false
    var truncated = false
    var truncationSource: LoomShapedLine?
    var rasterized = false
    weak var liveLayer: TextLayer?
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    var canReuseWrappedLines = false
    var gpuiText: GPUITextNote?
    var gpuiPlaced: GPUIText.Placed?
    #endif
    var piece: TextPieceRange?
    var pieceSource: UInt64 = 0

    var glyphInk: CGColor?? = .none
    var inkResolved = false

    static let inkPad = 3

    var hostGlyphInk: CGRect?
    static let inkLock = NSLock()
    var cachedInk: CGRect?
    private var lineInk: [(top: CGFloat, bottom: CGFloat)]?
    private var servingLimit = CGFloat.nan
    var pickerRun: PickerEmojiRaster.Run?

    let usesNativeFont: Bool

    init(key: TextKey, width: CGFloat, lines: [LoomShapedLine], origins: [CGPoint], size: CGSize, usesNativeFont: Bool = false) {
        self.usesNativeFont = usesNativeFont
        self.key = key
        self.checksHostRegistration = key.host != nil || key.hostFallback
        self.width = width
        self.lines = lines
        self.origins = origins
        self.size = size
    }

    func serves(_ w: CGFloat) -> Bool {
        if key.host != nil { return w >= size.width - 0.5 }
        if width == w { return true }
        if size.width <= w && w <= width && (lines.count <= 1 || !truncated || keepsTruncationWhenNarrowed) { return true }
        if w > width, !truncated, quotes.isEmpty, key.firstLineIndent == 0, key.truncation != TextKey.balance, size.width <= w {
            guard size.width < width || !lines.contains(where: { $0.flowWidth > width }) else { return false }
            return w < maxServingWidth()
        }
        return false
    }

    private var keepsTruncationWhenNarrowed: Bool {
        key.truncation == 0 && key.firstLineIndent == 0 && quotes.isEmpty
    }

    private func maxServingWidth() -> CGFloat {
        guard lines.count > 1 else { return .greatestFiniteMagnitude }
        let cached = Self.inkLock.withLock { servingLimit }
        if !cached.isNaN { return cached }
        let value = computeServingLimit()
        Self.inkLock.withLock { servingLimit = value }
        return value
    }

    private func computeServingLimit() -> CGFloat {
        var limit = CGFloat.greatestFiniteMagnitude
        let totalLength = string.length
        for i in 0 ..< lines.count - 1 {
            let r0 = lines[i].characterRange
            let r1 = lines[i + 1].characterRange
            let end0 = r0.location + r0.length
            guard end0 > r0.location, end0 <= totalLength, r1.location == end0, r1.length > 0, r1.location + r1.length <= totalLength else {
                return width
            }
            let tail = string.character(at: end0 - 1)
            if tail == 0x0A || tail == 0x0D || tail == 0x2028 || tail == 0x2029 {
                continue
            }
            guard tail == 0x20 else { return width }
            var p = r1.location
            let r1End = r1.location + r1.length
            while p < r1End {
                let c = string.character(at: p)
                if (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) {
                    p += 1
                } else {
                    break
                }
            }
            guard p > r1.location else { return width }
            let next = lines[i + 1]
            if next.mixesDirections, let first = next.directionRuns.first(where: { $0.range.location == r1.location })?.extent, first.minX >= 1 { return width }
            let (x0, x1) = next.offsets(of: NSRange(location: r1.location, length: p - r1.location), in: string)
            guard abs(x0) < 0.5, x1 > x0 else { return width }
            let lineFull = lines[i].metrics.width
            let needed = floor(lineFull + (x1 - x0) - 2)
            if needed < limit { limit = needed }
        }
        return limit
    }

    func smoothFonts(at scale: CGFloat) -> Bool { key.smooth || ((key.host != nil || usesNativeFont || key.font.designName == "app") && scale == 1) }

    var rasterOwner: AnyObject {
        if let host = key.host { return host }
        return self
    }

    private var drawsLineByLine: Bool {
        key.host == nil && piece == nil && inkColors == nil && spoilers.isEmpty && images.isEmpty && quotes.isEmpty && legacyStrikes.isEmpty
            && !underlined && !backgrounds.contains { $0.shape == .badge }
    }

    var drawsInBands: Bool {
        drawsLineByLine && !backgrounds.contains { $0.shape == .pill || $0.shape == .block }
    }

    func inkSpans(reusing known: ArraySlice<(top: CGFloat, bottom: CGFloat)> = []) -> [(top: CGFloat, bottom: CGFloat)] {
        if let cached = Self.inkLock.withLock({ lineInk }) { return cached }
        let spans = Array(known) + zip(lines, origins).dropFirst(known.count).map { inkSpan($0, at: $1) }
        Self.inkLock.withLock { lineInk = spans }
        return spans
    }

    func continues(_ old: TextBox) -> Bool {
        lines.count > 2 && old.lines.count > 2 && lines[0] === old.lines[0] && string !== old.string
    }

    func unchangedHeight(since old: TextBox) -> CGFloat? {
        guard drawsLineByLine, old.drawsLineByLine, usesNativeFont == old.usesNativeFont, key.smooth == old.key.smooth,
              key.font == old.key.font, lineHeight == old.lineHeight else { return nil }
        var kept = 0
        while kept < min(lines.count, old.lines.count), lines[kept] === old.lines[kept], origins[kept] == old.origins[kept] { kept += 1 }
        guard kept > 1, kept < lines.count else { return nil }
        let oldSpans = old.inkSpans(), spans = inkSpans(reusing: oldSpans[..<kept])
        var same = 0
        while same < min(backgrounds.count, old.backgrounds.count), backgrounds[same] == old.backgrounds[same] { same += 1 }
        let changed = backgrounds[same...] + old.backgrounds[same...]
        let earliest = changed.map(\.range.location).min() ?? .max
        func end(_ line: Int) -> Int {
            let range = lines[line].characterRange
            return range.location + range.length
        }
        while kept > 0, end(kept - 1) > earliest { kept -= 1 }
        for background in backgrounds[..<same].reversed() {
            guard kept > 0, NSMaxRange(background.range) >= end(kept - 1) else { break }
            while kept > 0, end(kept - 1) > background.range.location { kept -= 1 }
        }
        guard kept > 1 else { return nil }
        let top = origins[kept - 1].y - lineHeight
        guard (spans[kept...] + oldSpans[kept...]).allSatisfy({ $0.top > top }), changed.allSatisfy({ $0.ascent + LoomBackgroundFigure.blockPadding * 2 < lineHeight * 2 }) else { return nil }
        return top
    }

    var underlined: Bool {
        if key.underline { return true }
        return !key.spans.isNull && LoomSpans.hasUnderline(key.spans)
    }

    func isSpoiler(_ range: NSRange) -> Bool {
        spoilers.contains { NSIntersectionRange($0, range).length > 0 }
    }

    func spoilerRects() -> [CGRect] {
        if let hostSpoilerRects { return hostSpoilerRects }
        return rects(for: spoilers)
    }

    func rects(for ranges: [NSRange]) -> [CGRect] {
        var out: [CGRect] = []
        for i in 0..<lines.count {
            let line = lines[i]
            let lineRange = line.characterRange
            let metrics = line.metrics
            let y = origins[i].y - lineHeight + 2
            let h = lineHeight + ceil(metrics.descent - metrics.leading)
            for sourceRange in ranges {
                let range = NSIntersectionRange(sourceRange, lineRange)
                guard range.length > 0 else { continue }
                for span in visualSpans(range, in: line) {
                    out.append(CGRect(x: span.lowerBound + origins[i].x, y: y, width: span.upperBound - span.lowerBound, height: h))
                }
            }
        }
        return out
    }

    func emojiRects() -> [(rect: CGRect, id: String, spoiler: Bool)] {
        if let hostEmojiRects {
            return zip(hostEmojiRects, emojis).map { rect, emoji in
                let center = CGRect(x: rect.midX, y: rect.midY, width: 1, height: 1)
                return (rect, emoji.id, hostSpoilerRects?.contains { $0.intersects(center) } == true)
            }
        }
        let rects = embeddedRects(emojis.map { $0.range })
        return zip(rects, emojis).compactMap { rect, emoji in
            guard let rect else { return nil }
            return (rect, emoji.id, isSpoiler(emoji.range))
        }
    }

    func embeddedRects(_ ranges: [NSRange]) -> [CGRect?] {
        Self.embeddedRects(ranges, lines: lines, origins: origins, truncated: truncated)
    }

    static func embeddedRects(_ ranges: [NSRange], lines: [LoomShapedLine], origins: [CGPoint], truncated: Bool = true) -> [CGRect?] {
        var out = [CGRect?](repeating: nil, count: ranges.count)
        for (line, origin) in zip(lines, origins) {
            let lineRange = line.characterRange
            let pending = ranges.indices.filter { out[$0] == nil && NSIntersectionRange(lineRange, ranges[$0]) == ranges[$0] }
            guard !pending.isEmpty else { continue }
            let metrics = line.metrics
            let ascent = metrics.ascent, descent = metrics.descent
            for (n, extent) in zip(pending, line.glyphExtents(of: pending.map { ranges[$0] })) {
                let start = ranges[n].location, end = NSMaxRange(ranges[n])
                var secondary: CGFloat = 0
                if extent == nil || lineRange.location != start, truncated || (extent?.minX ?? 0) <= 0 {
                    let caret = line.caret(at: start)
                    if lineRange.location != start, caret.primary == 0 { continue }
                    secondary = caret.secondary
                }
                let left: CGFloat, right: CGFloat
                if let extent {
                    left = floor(extent.minX)
                    right = ceil(extent.maxX)
                } else {
                    left = floor(secondary)
                    right = ceil(line.caret(at: end).secondary)
                }
                guard abs(right - left) < 200 else { continue }
                var width = floor(abs(right - left))
                if Int(width) % 2 != 0 { width += 1 }
                let rect = CGRect(x: floor(min(left, right)) + 1, y: floor(descent - (ascent + descent)), width: width, height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
                out[n] = rect.offsetBy(dx: floor(origin.x), dy: origin.y)
            }
        }
        return out
    }

    func spoiler(at p: CGPoint) -> Bool {
        spoilerRects().contains { $0.contains(p) }
    }

    func backgroundFigures(within visible: ClosedRange<CGFloat>? = nil) -> [(figure: LoomBackgroundFigure, color: CGColor)] {
        LoomSpanBackground.figures(backgrounds, lines: zip(lines, origins).map { ($0.characterRange, $1) }, lineHeight: lineHeight, within: visible, metrics: { lines[$0].metrics }) { line, range, isHighlight in
            let spans = isHighlight ? highlightSpans(range, in: lines[line]) : visualSpans(range, in: lines[line])
            return (spans[0].lowerBound, spans[spans.count - 1].upperBound, 0)
        }
    }

    func link(at p: CGPoint) -> String? {
        linkHit(at: p)?.target
    }

    func linkHit(at p: CGPoint) -> (target: String, frame: CGRect, range: NSRange?, header: String?)? {
        for quote in quotes {
            if let target = quote.link, let frame = quote.headerFrame, frame.contains(p) { return (target, frame, nil, quote.headerText) }
        }
        guard !links.isEmpty else { return nil }
        for (line, o) in zip(lines, origins) {
            let metrics = line.metrics
            let w = metrics.width, ascent = metrics.ascent, descent = metrics.descent
            guard p.y >= o.y - ascent, p.y <= o.y + descent, p.x >= o.x, p.x <= o.x + w else { continue }
            let r = line.characterRange
            for link in links where link.range.location >= 0 && link.range.length > 0 && link.range.length <= string.length - link.range.location {
                let lo = max(link.range.location, r.location), hi = min(link.range.location + link.range.length, r.location + r.length)
                guard lo < hi else { continue }
                for span in visualSpans(NSRange(location: lo, length: hi - lo), in: line) {
                    let frame = CGRect(x: o.x + span.lowerBound, y: o.y - ascent, width: span.upperBound - span.lowerBound, height: ascent + descent)
                    if frame.contains(p) { return (link.target, frame, link.range, nil) }
                }
            }
        }
        return nil
    }
}
