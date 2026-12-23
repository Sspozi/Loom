import CLoomHost
import Foundation
import LoomCore

struct Span: Hashable {
    var text: String
    var face: Face
    var flags: UInt32 = 0
    var ink = Ink(0, 0, 0)
    var gap = 0.0
    var kern = 0.0
    var attachment: Double?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.face == rhs.face && lhs.flags == rhs.flags && lhs.ink == rhs.ink && lhs.gap == rhs.gap
            && lhs.kern == rhs.kern && lhs.attachment == rhs.attachment && lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }
}

final class TextBlock {
    fileprivate(set) var id: UInt32 = 0
    let lines: Int
    let size: CGSize
    let truncated: Bool
    let baselines: [Double]
    let widths: [Double]
    let height: Double
    let ascent: Double
    let descent: Double
    let lineMetrics: [LoomLineMetrics]
    let quotes: [QuoteBox]
    private let insets: [Double]
    private let middles: [Double]
    private let bounds: [Range<Int>]
    private let rightToLeft: [Bool]
    var stamp = 0

    fileprivate init(_ key: Typesetter.Key, titles: [TextBlock?], shaper: HostTextShaper) {
        let text = LoomClusterText(key.spans.map { span in
            .init(span.text, style: shaper.style(span.face, italic: span.flags & 1 != 0, kern: span.kern, attachment: span.attachment, gap: span.gap))
        }, shaper: shaper)
        let face = key.base ?? key.spans.first?.face ?? Face(family: "", size: 13, weight: 400)
        let metrics = shaper.metrics(face)
        ascent = metrics.ascent
        descent = metrics.descent
        let grid: LoomLineGrid
        if let height = key.lineHeight {
            grid = LoomLineGrid(ascent: CGFloat(ascent), descent: CGFloat(descent), fixedHeight: CGFloat(height))
        } else {
            let line = CGFloat((ascent + descent).rounded(.down))
            grid = LoomLineGrid(height: line, spacing: LoomTextBaseline.spacing(lineHeight: line))
        }
        height = Double(grid.advance)
        let width = CGFloat(key.width), shortens = key.truncation == .middle || key.truncation == .start
        let limit = key.limit > 0 ? key.limit : shortens ? 1 : Int.max
        let breaker = text.breaker()
        let measurer = LoomClusterBreaker.Measurer(breaker)
        func last(_ start: Int, _ count: Int, _ room: CGFloat) -> (line: LoomClusterBreaker.Measurer.Line, source: LoomClusterBreaker.Measurer.Line, isCut: Bool) {
            measurer.lastLine(at: start, count: count, width: room, truncation: key.truncation.cut) {
                LoomClusterText([.init("\u{2026}", style: shaper.style(face))], shaper: shaper).breaker().rest(at: 0)
            }
        }
        let flowed: [LoomClusterBreaker.Measurer.Line]
        var origins: [CGPoint], size: CGSize
        if key.quotes.isEmpty {
            var flow = LoomTextFlow<LoomClusterBreaker.Measurer.Line>(grid: grid, width: width)
            flow.wrap(measurer, breakWidth: key.truncation == .balance && limit == .max ? measurer.balancedWidth(width) : width,
                      indent: CGFloat(min(key.indent, max(0, key.width - 1))), limit: limit, clips: key.truncation == .clip) { start, count, room in
                let fitted = last(start, count, room)
                return (fitted.line, fitted.source)
            }
            (flowed, origins, size, truncated) = (flow.lines, flow.origins, flow.size, flow.truncated)
            quotes = []
        } else {
            let layout = TextQuoteLayout(measurer, length: text.length, width: width, limit: limit, quotes: key.quotes.map { ($0.range, $0.quote) },
                                         headerWidths: titles.map { $0?.size.width }, lineHeight: grid.lineHeight, spacing: grid.spacing, lift: 0,
                                         clips: key.truncation == .clip) { start, _ in
                let fitted = last(start, measurer.count(at: start, width: width), width)
                return (fitted.line, fitted.isCut)
            }
            (flowed, origins, truncated) = (layout.lines, layout.origins, layout.truncated)
            size = CGSize(width: ceil(layout.width), height: layout.height)
            quotes = layout.boxes.map { QuoteBox(frame: $0.frame, quote: key.quotes[$0.quote].quote, title: titles[$0.quote]) }
        }
        let string = text.string, isHardEnd = string.utf8.last == 0x0A
        let units = string.utf16
        func byte(_ offset: Int) -> Int { string.utf8.distance(from: string.startIndex, to: units.index(string.startIndex, offsetBy: offset)) }
        func end(_ line: LoomClusterBreaker.Measurer.Line) -> Int {
            let end = byte(NSMaxRange(line.characterRange))
            return end > 0 && line.characterRange.length > 0 && string.utf8[string.utf8.index(string.startIndex, offsetBy: end - 1)] == 0x0A ? end - 1 : end
        }
        loom_text_begin()
        for span in key.spans {
            if let width = span.attachment {
                loom_text_attachment(HostTextShaper.plain(span.text), Float(span.face.size), Float(width), Float(span.gap))
            } else {
                loom_text_span(HostTextShaper.plain(span.text), span.face.family, Float(span.face.size), Float(span.face.weight), span.flags | (span.face.tabular ? 8 : 0),
                               span.ink.packed, Float(span.gap), Float(span.kern))
            }
        }
        var ink = key.spans.first?.ink ?? Ink(0, 0, 0)
        if let last = flowed.last, last.cut != nil {
            var range = NSRange()
            let room = width - origins[flowed.count - 1].x
            let near = min(text.length - 1, breaker.clusterEnd(at: last.characterRange.location, width: room))
            var location = 0
            for span in key.spans {
                range = NSRange(location: location, length: span.text.utf16.count)
                if NSLocationInRange(near, range) { ink = span.ink; break }
                location = NSMaxRange(range)
            }
        }
        loom_text_base(face.family, Float(face.size), Float(face.weight), face.tabular ? 8 : 0, ink.packed)
        var bounds = flowed.map { byte($0.characterRange.location)..<end($0) }
        for (line, bytes) in zip(flowed, bounds) {
            loom_text_line(UInt32(bytes.lowerBound), UInt32(bytes.upperBound), line.cut != nil, UInt32(byte(line.cut?.lowerBound ?? 0)), UInt32(byte(line.cut?.upperBound ?? 0)))
        }
        if key.editing, isHardEnd, !truncated, bounds.count < limit {
            let last = UInt32(string.utf8.count)
            loom_text_line(last, last, false, 0, 0)
            bounds.append(Int(last)..<Int(last))
            origins.append(CGPoint(x: 0, y: grid.baseline(origins.count)))
            size.height += grid.advance
        }
        id = loom_text_end()
        self.bounds = bounds
        rightToLeft = key.natural ? flowed.map(\.flowsRightToLeft) : []
        self.size = size
        lines = bounds.count
        lineMetrics = flowed.map(\.metrics)
        baselines = origins.map { Double($0.y) }
        insets = origins.map { Double($0.x) }
        let middle = key.quotes.isEmpty ? grid.baseline(0) - grid.advance / 2 : CGFloat(ascent - descent) / 2
        middles = origins.map { Double($0.y - middle) }
        let id = id
        widths = bounds.indices.map { Double(loom_text_line_width(id, UInt32($0))) }
    }

    deinit { loom_text_free(id) }

    func x(_ line: Int, _ byte: Int) -> Double { Double(loom_text_x(id, UInt32(line), UInt32(byte))) }
    func byte(_ line: Int, _ x: Double) -> Int { Int(loom_text_byte(id, UInt32(line), Float(x))) }
    func start(_ line: Int) -> Int { bounds.indices.contains(line) ? bounds[line].lowerBound : 0 }
    func end(_ line: Int) -> Int { bounds.indices.contains(line) ? bounds[line].upperBound : 0 }

    func line(at y: Double) -> Int { (1..<max(1, lines)).last { middles[$0 - 1] + middles[$0] <= y * 2 } ?? 0 }

    func lead(_ line: Int, width: Double, align: Align) -> Double {
        guard widths.indices.contains(line) else { return 0 }
        let start = insets[line]
        guard quotes.isEmpty else { return start + shift(width: width, align: align) }
        if rightToLeft.indices.contains(line), rightToLeft[line] { return max(start, Double(size.width) - widths[line]) }
        switch align {
        case .center: return start + max(0, ((width - start - widths[line]) / 2).rounded())
        case .end: return max(start, width - widths[line])
        default: return start
        }
    }

    func rects(_ from: Int, _ to: Int, origin: (Int) -> CGPoint = { _ in .zero }) -> [CGRect] {
        (0..<lines).compactMap { line in
            let last = end(line)
            let a = max(from, start(line)), b = min(to, last)
            guard a < b else { return nil }
            return rect(line, a..<b, lineEnd: last, at: origin(line))
        }
    }

    func forEachImageRect(_ marks: [Mark], origin: (Int) -> CGPoint, draw: (String, CGRect, Double, Double?) -> Void) {
        Mark.imageFragments(marks, lines: lines, bounds: { start($0)..<end($0) }) { name, line, bytes, _, shown, height in
            let extent = extent(line, bytes), at = origin(line)
            draw(name, CGRect(x: Double(at.x) + extent.left, y: Double(at.y) + baselines[line] - ascent, width: extent.right - extent.left, height: ascent + descent), shown, height)
        }
    }

    func extent(_ line: Int, _ bytes: Range<Int>) -> (left: Double, right: Double, gap: Double) {
        let extent = loom_text_extent(id, UInt32(line), UInt32(bytes.lowerBound), UInt32(bytes.upperBound))
        return (Double(extent.left), Double(extent.right), Double(extent.gap))
    }

    private func rect(_ line: Int, _ bytes: Range<Int>, lineEnd: Int, at: CGPoint) -> CGRect {
        let left = x(line, bytes.lowerBound), right = bytes.upperBound == lineEnd ? widths[line] : x(line, bytes.upperBound)
        return CGRect(x: Double(at.x) + min(left, right), y: Double(at.y) + baselines[line] - ascent,
                      width: abs(right - left), height: ascent + descent)
    }
}

final class Typesetter: TextMeasurer, LoomSpanTextLayout {
    enum Truncation: Int {
        case end, middle, start, balance, clip

        init(_ value: UInt8) { self = Self(rawValue: Int(value)) ?? .end }

        var cut: LoomTextTruncation {
            switch self {
            case .middle: return .middle
            case .start: return .start
            default: return .end
            }
        }
    }

    struct Key: Hashable {
        var spans: [Span]
        var quotes: [Quoted] = []
        var width: Double
        var limit = 0
        var truncation = Truncation.end
        var indent = 0.0
        var lineHeight: Double?
        var base: Face?
        var editing = false
        var natural = false
        var secret = false
    }

    struct Content {
        var spans: [Span]
        var marks: [Mark]
        var backgrounds: [LoomSpanBackground<Ink>] = []
        var quotes: [Quoted] = []
        var tint: Ink?
        var lineHeight: Double?
        var base: Face?
        var secret = false
    }

    var palette: Palette { didSet { generation += 1 } }
    private(set) var generation = 0
    let images: Images
    let shaper = HostTextShaper()
    let spoilers = Spoilers()
    var rects: (TextBlock, Mark, (Int) -> CGPoint) -> [CGRect] = { $0.rects($1.start, $1.end, origin: $2) }
    var edges: (TextBlock, [Int]) -> [Double]? = { block, bytes in
        guard block.lines == 1, !block.truncated else { return nil }
        let end = block.end(0)
        return bytes.map { $0 == end ? block.widths[0] : block.x(0, $0) }
    }
    var grown: [(field: Element, untouched: Bool, end: CGFloat)] = []
    private(set) var blocks: [Key: TextBlock] = [:]
    private var secrets: [String: String] = [:]
    private var frame = 0
    private var waiting: [ObjectIdentifier: (element: Element, images: Set<String>)] = [:]

    init(palette: Palette, images: Images) {
        self.palette = palette
        self.images = images
    }

    func sweep() {
        for (key, (element, names)) in waiting where !names.allSatisfy(images.loading) {
            element.invalidateLayout()
            waiting[key] = nil
        }
        frame += 1
        guard frame % 64 == 0 else { return }
        blocks = blocks.filter { $0.value.stamp + 128 > frame }
    }

    func setSecret(_ text: String?, for name: String) -> Bool {
        guard secrets[name] != text else { return false }
        secrets[name] = text
        generation += 1
        return true
    }

    private func secret(_ s: ElementStyle) -> String {
        guard let text = secrets[s.secretText] else { return "" }
        let format = s.secretFormat
        return format.range(of: "%@").map { format.replacingCharacters(in: $0, with: text) } ?? text
    }

    func block(_ key: Key) -> TextBlock {
        if key.secret { return shaper.withoutRemembering { TextBlock(key, titles: [], shaper: shaper) } }
        if let known = blocks[key] {
            known.stamp = frame
            return known
        }
        let titles = key.quotes.map { $0.title.map { block(Key(spans: [$0], width: .infinity, limit: 1)) } }
        let made = TextBlock(key, titles: titles, shaper: shaper)
        made.stamp = frame
        blocks[key] = made
        return made
    }

    func keep(_ block: TextBlock) { block.stamp = frame }

    func line(_ text: String, _ face: Face, _ ink: Ink, width: Double = .infinity) -> TextBlock {
        block(Key(spans: [Span(text: text.isEmpty ? "\u{200b}" : text, face: face, ink: ink)], width: width, limit: 1))
    }

    func content(_ e: Element, drawing: Bool = false) -> Content {
        let s = e.style
        var spec = e.effectiveFont
        if !s.counter.isEmpty, spec.monospaced != true { spec.digits = true }
        let base = palette.ink(e.effectiveForeground, "text")
        var flags: UInt32 = 0
        if s.underline { flags |= 2 }
        if s.strikethrough { flags |= 4 }
        let face = palette.face(spec)
        let lineHeight = spec.lineHeight(pointSize: CGFloat(face.size)).map { Double($0) }
        let parsed = s.markdown.isEmpty && s.spans.isNull ? nil : e.textRuns
        let shown = drawing || parsed?.hasSpoiler == true ? spoilers.shown(e, parsed, drawing: drawing) : 0
        if let parsed, !parsed.isPlain, !parsed.string.isEmpty {
            var rich = content(parsed.rich, spec, base, flags, kern: Double(s.kerning), link: s.markdownLinkInk, shown: shown, for: e)
            rich.lineHeight = lineHeight
            rich.base = face
            return rich
        }
        let secret = !s.secretText.isEmpty
        let text = secret ? self.secret(s) : parsed?.string ?? s.rawText
        let span = Span(text: text.isEmpty ? "\u{200b}" : text, face: face, flags: flags, kern: Double(s.kerning))
        return Content(spans: [span], marks: [], tint: base, lineHeight: lineHeight, secret: secret)
    }

    func loomSpanTextSize(_ spans: Value, style s: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        let rich = s.markdown.isEmpty ? LoomSpans.parse(spans) : LoomSpans.parse(spans, markdown: s.markdown, boldInk: s.markdownInk, linkWeight: s.markdownLink)
        guard !rich.string.isEmpty else { return (.zero, 0) }
        let content = content(rich, s.font, Ink(0, 0, 0), 0, kern: Double(s.kerning), link: nil, shown: 1)
        let made = block(Key(spans: content.spans, quotes: content.quotes, width: maxWidth < .greatestFiniteMagnitude ? Double(maxWidth) : .infinity, limit: lineLimit ?? 0,
                             truncation: Truncation(s.truncation), base: palette.face(s.font)))
        return (made.size, made.lines)
    }

    func badge(_ value: Value) -> Placed? {
        let rich = LoomSpans.parse(value.asString == nil ? value : .list([.record(["text": value])]))
        guard !rich.string.isEmpty else { return nil }
        let content = content(rich, Style().font, palette.ink(nil, "text"), 0, kern: 0, link: nil, shown: 1)
        let block = block(Key(spans: content.spans, width: .infinity, limit: 1, base: palette.face(Style().font)))
        return Placed(content: content, block: block, align: .start, width: Double(block.size.width), origin: .zero)
    }

    private func content(_ rich: LoomRichText, _ spec: FontSpec, _ base: Ink, _ flags: UInt32, kern: Double, link: ColorRef?, shown: Double, for element: Element? = nil) -> Content {
        let length = rich.string.utf16.count
        let bytes = rich.string.utf8
        let ascii = bytes.count == length
        var source: [UInt16] = []
        var spans: [Span] = [], marks: [Mark] = [], backgrounds: [LoomSpanBackground<Ink>] = []
        var offset = 0
        for run in rich.runs where run.location >= 0 && run.length >= 0 && run.location + run.length <= length {
            let piece: String
            if run.location == 0 && run.length == length {
                piece = rich.string
            } else if ascii {
                let start = bytes.index(bytes.startIndex, offsetBy: run.location)
                let end = bytes.index(start, offsetBy: run.length)
                piece = String(decoding: bytes[start..<end], as: UTF8.self)
            } else {
                if source.isEmpty { source = Array(rich.string.utf16) }
                piece = String(decoding: source[run.location..<(run.location + run.length)], as: UTF16.self)
            }
            var font = spec
            if let style = run.style, palette.fonts[style] != nil { font.style = style; font.size = nil; font.weight = nil }
            if let size = run.size { font.size = CGFloat(size) }
            if let weight = run.weight { font.weight = weight }
            if run.mono || run.code { font.monospaced = true }
            if run.code, run.size == nil { font.size = CGFloat(max(1, palette.face(font).size - 1)) }
            var face = palette.face(font)
            if run.rounded { face.family = Palette.rounded }
            var span = Span(text: piece, face: face, flags: flags, ink: base, kern: run.kern ?? kern)
            if run.italic { span.flags |= 1 }
            if run.underline { span.flags |= 2 }
            if run.strike { span.flags |= 4 }
            if let color = run.color { span.ink = palette.ink(color, "text") } else if run.link != nil { span.ink = palette.ink(link ?? .token("link"), "accent") }
            var mark = Mark(start: offset, end: offset + piece.utf8.count, link: run.link, spoiler: run.spoiler, shown: run.spoiler ? shown * shown * (3 - 2 * shown) : 1)
            if let image = run.image ?? run.emoji {
                mark.image = image
                let own = run.image.flatMap { size($0, for: element) }
                mark.height = own.map { Double($0.height) }
                span.attachment = own.map { Double($0.width) } ?? (face.size * 1.25).rounded(.up)
            }
            if run.spoiler { span.ink = span.ink.faded(mark.shown) }
            if let ink = run.background.map({ palette.ink($0, "surface") }), ink.a > 0 {
                let metrics = shaper.metrics(face), range = NSRange(location: offset, length: piece.utf8.count)
                let background = LoomSpanBackground(run, range: range, color: ink.faded(mark.shown), ascent: CGFloat(metrics.ascent), descent: CGFloat(metrics.descent))
                if !spans.isEmpty { spans[spans.count - 1].gap += Double(background.textGap) }
                span.gap = Double(background.textGap)
                backgrounds.append(background)
            }
            if mark.link != nil || mark.image != nil || mark.spoiler { marks.append(mark) }
            offset += piece.utf8.count
            spans.append(span)
        }
        return Content(spans: spans, marks: marks, backgrounds: backgrounds, quotes: quoted(rich, spec))
    }

    func block(_ e: Element, content: Content, width: CGFloat) -> TextBlock {
        let s = e.style
        return block(Key(spans: content.spans, quotes: content.quotes, width: width.isFinite ? Double(width) : .infinity, limit: s.lineLimit, truncation: Truncation(s.truncation),
                         indent: Double(s.firstLineIndent), lineHeight: content.lineHeight, base: content.base, natural: s.naturalTextAlignment, secret: content.secret))
    }

    func marks(_ e: Element, at local: CGPoint, slop: CGFloat = 0) -> [Mark] {
        let content = content(e)
        guard !content.marks.isEmpty || !content.quotes.isEmpty else { return [] }
        let placed = placed(e, content: content), block = placed.block
        let point = CGPoint(x: local.x - placed.origin.x, y: local.y - placed.origin.y)
        return placed.headers.filter { $0.frame.contains(local) }.map { Mark(start: 0, end: 0, link: $0.target) } + content.marks.filter { mark in
            rects(block, mark) { CGPoint(x: block.lead($0, width: placed.width, align: placed.align), y: 0) }.contains { $0.insetBy(dx: 0, dy: -slop).contains(point) }
        }
    }

    func block(_ e: Element, width: CGFloat) -> TextBlock { block(e, content: content(e), width: width) }

    func links(_ e: Element) -> [(text: String, target: String, frame: CGRect)] {
        let content = content(e)
        guard content.hasLinks else { return [] }
        let layout = placed(e, content: content)
        let bytes = Array(layout.text.utf8)
        return layout.headers + content.marks.compactMap { mark in
            guard let target = mark.link, mark.end <= bytes.count else { return nil }
            let frame = layout.rects(mark.start..<mark.end).reduce(CGRect.null) { $0.union($1) }
            guard !frame.isNull else { return nil }
            return (String(decoding: bytes[mark.start..<mark.end], as: UTF8.self), target, frame)
        }
    }

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let made = block(element, width: maxWidth)
        element.textLayout = made
        return made.size
    }

    func textBrokeLines(_ element: Element) -> Bool? { (element.textLayout as? TextBlock).flatMap { $0.lines > 0 ? $0.truncated || $0.lines > 1 : nil } }

    func firstBaseline(_ element: Element) -> CGFloat? { (element.textLayout as? TextBlock)?.baselines.first.map { CGFloat($0) } }

    func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? {
        let sample = line("Hg", palette.face(element.effectiveFont), Ink(0, 0, 0))
        return (height - sample.size.height) / 2 + CGFloat(sample.baselines.first ?? 0)
    }

    private func size(_ image: String, for element: Element?) -> CGSize? {
        if let size = images.size(image) { return size }
        if let element, images.loading(image) { waiting[ObjectIdentifier(element), default: (element, [])].images.insert(image) }
        return nil
    }

    func imageSize(_ element: Element) -> CGSize {
        let s = element.style
        if s.width == nil, s.height == nil, !s.image.isEmpty, let box = size(s.image, for: element) {
            guard !s.checkmark.isEmpty, let mark = size(s.checkmark, for: element) else { return box }
            return CGSize(width: max(box.width, mark.width), height: max(box.height, mark.height))
        }
        let side = CGFloat(palette.face(element.effectiveFont).size)
        let w = s.width.flatMap { $0.isFinite ? $0 : nil }, h = s.height.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: w ?? h ?? side + 4, height: h ?? w ?? side + 4)
    }

    func segmentWidths(_ options: [LoomSegmentOption], _ element: Element) -> [CGFloat] {
        let face = palette.face(element.effectiveFont)
        return options.map { line($0.title, face, Ink(0, 0, 0)).size.width + $0.iconsWidth + 32 }
    }

    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        let s = element.style
        switch element.kind {
        case .segments:
            let titles = LoomSegmentOption.read(s.steps)
            if GlassSetting.active == .gpui, !s.disabled, !titles.isEmpty, let size = MetalGlassSegmentSize(name: s.glassSize) {
                let face = Face(family: Palette.system, size: MetalGlassSegmentedLayout.fontSize, weight: 400)
                let layout = MetalGlassSegmentedLayout(labels: titles.map(\.title), advances: titles.map { Double(line($0.title, face, Ink(0, 0, 0)).size.width) }, size: size)
                return maxWidth.isFinite ? CGSize(width: min(layout.controlSize.width, maxWidth), height: layout.controlSize.height) : layout.controlSize
            }
            return SegmentsLayout.measure(element, self, maxWidth: maxWidth)
        case .tokenField:
            let width = maxWidth.isFinite ? maxWidth : 200
            return CGSize(width: width, height: min(tokens(element, width: width).height, TokenList.tallest))
        case .textField where s.lineLimit > 1 || Field.wrapsPlaceholder(element):
            let width = maxWidth.isFinite ? maxWidth : 200, inner = width - Field.inset(element) - 8
            let field = Field.block(element, self, width: inner)
            var lines = min(field.lines, max(1, s.lineLimit))
            if Field.wrapsPlaceholder(element) { lines = max(lines, Field.block(element, self, width: inner, text: "").lines) }
            return CGSize(width: width, height: max(28, Double(lines) * field.height + Field.margin * 2))
        case .chart, .chartLegend: return measureChart(element, width: maxWidth)
        default:
            return nil
        }
    }
}

extension LoomSegmentOption {
    var iconsWidth: CGFloat { icons.isEmpty ? 0 : CGFloat(icons.count) * 19 + 1 }
}
