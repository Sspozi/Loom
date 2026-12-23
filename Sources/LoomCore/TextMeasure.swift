import Foundation
import LoomGeometry
#if canImport(AppKit) && canImport(CoreText)
import CoreText

public protocol LoomTextFontProvider: AnyObject {
    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont?
}

#endif

public protocol LoomSpanTextLayout: AnyObject {
    func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)?
}

public enum LoomTextMeasure {
    public static let glyphCountLimit = 4096

    public static func width(_ value: Value?) -> CGFloat {
        guard let w = value?.asDouble, w.isFinite, w > 0 else { return .greatestFiniteMagnitude }
        return CGFloat(w)
    }

    public static func lineLimit(_ value: Value?) -> Int? {
        guard let n = value?.asInt, n > 0 else { return nil }
        return n
    }

    static let measuredFontFields: [(String, PropKey)] = [("style", .font), ("size", .fontSize), ("weight", .fontWeight), ("design", .fontDesign), ("features", .fontFeatures), ("kern", .kerning), ("truncation", .truncation), ("markdown", .markdown)]

    public static func rendererStyle(_ font: Value) -> Style? {
        var style = Style()
        switch font {
        case let .record(r):
            guard r["name"] == nil else { return nil }
            for (field, key) in measuredFontFields {
                if let value = r[field] { style.apply(key, value) }
            }
            if r["monospaced"]?.isTruthy == true {
                style.apply(.monospaced, .bool(true))
            } else if r["digits"]?.isTruthy == true {
                style.apply(.monospaced, .string("digits"))
            }
        case .int, .double:
            style.apply(.font, font)
        default:
            return nil
        }
        return style
    }

    static func hostMeasurement(_ name: String, _ args: [Value], layout: LoomSpanTextLayout) -> Value? {
        let spans: Value
        switch args.first ?? .null {
        case let .list(items): spans = .list(items)
        case let .spans(parsed): spans = .spans(parsed)
        case let .string(text): spans = .spans(LoomParsedSpans(plain: text))
        default: return nil
        }
        let font = args.count > 1 && !args[1].isNull ? args[1] : .int(13)
        guard let style = rendererStyle(font) else { return nil }
        if LoomSpans.plainText(spans).isEmpty {
            return name == "text.drawingSize" ? .list([.double(0), .double(0)]) : .list([.double(0), .double(0), .int(0)])
        }
        let maxWidth = width(args.count > 2 ? args[2] : nil)
        let lines = lineLimit(args.count > 3 ? args[3] : nil)
        guard let result = layout.loomSpanTextSize(spans, style: style, maxWidth: maxWidth, lineLimit: lines) else { return nil }
        let w = Double(result.size.width)
        let h = Double(result.size.height)
        guard w.isFinite, h.isFinite, w >= 0, h >= 0, result.lines >= 0 else { return nil }
        if name == "text.drawingSize" { return .list([.double(w), .double(h)]) }
        return .list([.double(name == "text.measure" ? w.rounded(.up) : w), .double(h), .int(result.lines)])
    }

    static func outlineTransform(at position: LoomPoint, advance: CGFloat) -> LoomTransform {
        LoomTransform(a: 1, b: 0, c: 0, d: -1, tx: position.x - advance / 2, ty: -position.y)
    }

    static func outlineRect(_ bounds: LoomRect, scale: CGFloat) -> LoomRect {
        let ink = bounds.insetBy(dx: -2 / scale, dy: -2 / scale)
        return LoomRect(x: floor(ink.minX * scale) / scale, y: floor(ink.minY * scale) / scale,
                        width: ceil(ink.width * scale + 1) / scale, height: ceil(ink.height * scale + 1) / scale)
    }

    #if canImport(AppKit) && canImport(CoreText)
    public struct FontKey: Hashable {
        public var size: CGFloat
        public var weight: String
        public var design: String
        public var monospaced: Bool
        public var digits: Bool
        public var features: String = ""
        public var name: String = ""
        public var kern: CGFloat = 0
        public var style: String = ""
        public var explicitWeight: Bool = false
        public var explicitSize: Bool = false
        public var truncation: String = ""
        public var markdown: String = ""
    }

    struct StyleKey: Hashable {
        let name: String
        let size: CGFloat
    }

    struct MeasureKey: Hashable {
        let text: String
        let font: FontKey
        let width: CGFloat
        let lineLimit: Int
        let exact: Bool
        enum Mode { case shaped, drawing, container }
        var mode = Mode.shaped
        var spans: Value = .null
        var styleFont: StyleKey? = nil
    }

    public struct Shaped {
        public let lines: [CTLine]
        public let width: CGFloat
        public let lineHeight: CGFloat
        public let spacing: CGFloat
        public let font: LoomFont

        public var height: CGFloat { CGFloat(lines.count) * (lineHeight + spacing) }
    }

    public typealias HostFont = (_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont
    static let lock = NSLock()
    static var fonts: [FontKey: LoomFont] = [:]
    static var frames: [MeasureKey: Value] = [:]
    static var containers: [MeasureKey: Value] = [:]
    package struct MeasureCache<Key: Hashable, Measurement> {
        private var values: [Key: Measurement] = [:]
        private var ring: [Key] = []
        private var next = 0
        let limit: Int

        package init(limit: Int) {
            precondition(limit > 0)
            self.limit = limit
        }

        package subscript(key: Key) -> Measurement? { values[key] }

        package mutating func insert(_ value: Measurement, for key: Key) {
            guard values.updateValue(value, forKey: key) == nil else { return }
            if ring.count < limit {
                ring.append(key)
            } else {
                values.removeValue(forKey: ring[next])
                ring[next] = key
                next = (next + 1) % limit
            }
        }
    }

    static var sizes = MeasureCache<MeasureKey, [Double]>(limit: cacheLimit)
    static var hostFont: HostFont?
    static var hostDigitFont: HostFont?
    static var revision = 0

    public static func setHostFont(_ provider: HostFont?, digits: HostFont? = nil) {
        lock.lock()
        hostFont = provider
        hostDigitFont = digits
        revision += 1
        fonts.removeAll()
        frames.removeAll(keepingCapacity: true)
        containers.removeAll(keepingCapacity: true)
        sizes = MeasureCache(limit: cacheLimit)
        lock.unlock()
    }
    static let cacheLimit = 512

    public static func fontKey(_ value: Value) -> FontKey {
        var key = FontKey(size: 13, weight: "regular", design: "", monospaced: false, digits: false)
        switch value {
        case let .record(r):
            if let size = r["size"]?.asDouble, size.isFinite { key.size = CGFloat(max(1, min(200, size))); key.explicitSize = true }
            if let weight = r["weight"]?.asString { key.weight = weight; key.explicitWeight = true }
            if let style = r["style"]?.asString, style.utf8.count <= 64 { key.style = style }
            if let truncation = r["truncation"]?.asString, truncation == "middle" || truncation == "start" { key.truncation = truncation }
            if let markdown = r["markdown"]?.asString, markdown.utf8.count <= 16 { key.markdown = markdown }
            if let design = r["design"]?.asString, design != "default" { key.design = design }
            key.monospaced = r["monospaced"]?.isTruthy ?? false
            key.digits = r["digits"]?.isTruthy ?? false
            if let name = r["name"]?.asString, name.utf8.count <= 128 { key.name = name }
            if let kern = r["kern"]?.asDouble, kern.isFinite { key.kern = CGFloat(max(-100, min(100, kern))) }
            if case let .list(tags)? = r["features"] {
                key.features = tags.compactMap { $0.asString }.filter { tag in tag.utf8.count == 4 && tag.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 | 0x20 >= 97 && $0 | 0x20 <= 122) } }.joined(separator: ",")
            }
        default:
            if let size = value.asDouble, size.isFinite { key.size = CGFloat(max(1, min(200, size))) }
        }
        return key
    }

    public static func font(_ value: Value) -> LoomFont { font(fontKey(value)) }

    public static func font(_ key: FontKey, fonts: LoomTextFontProvider?) -> LoomFont {
        guard !key.style.isEmpty, let fonts,
              let styled = fonts.loomTextFont(style: key.style, weight: key.explicitWeight ? key.weight : nil, size: key.explicitSize ? key.size : nil) else { return font(key) }
        return styled
    }

    static func styleKey(_ key: FontKey, fonts: LoomTextFontProvider?) -> StyleKey? {
        guard !key.style.isEmpty, fonts != nil else { return nil }
        let resolved = font(key, fonts: fonts)
        return StyleKey(name: resolved.fontName, size: resolved.pointSize)
    }

    static func truncationType(_ name: String) -> CTLineTruncationType {
        switch name {
        case "middle": return .middle
        case "start": return .start
        default: return .end
        }
    }

    public static func font(_ key: FontKey) -> LoomFont {
        lock.lock()
        let known = fonts[key]
        let provider = hostFont
        let digitsProvider = hostDigitFont
        let resolvedRevision = revision
        lock.unlock()
        if let known { return known }
        let weight = fontWeight(key.weight)
        var made: LoomFont
        if key.digits {
            made = digitsProvider?(key.size, weight) ?? LoomFont.monospacedDigitSystemFont(ofSize: key.size, weight: weight)
        } else if key.monospaced {
            made = LoomFont.monospacedSystemFont(ofSize: key.size, weight: weight)
        } else if !key.name.isEmpty, let named = LoomFont.named(key.name, size: key.size) {
            made = named
        } else {
            made = provider?(key.size, weight) ?? LoomFont.systemFont(ofSize: key.size, weight: weight)
        }
        if !key.design.isEmpty { made = made.designed(key.design, size: key.size) }
        if !key.features.isEmpty { made = made.featured(key.features, size: key.size) }
        lock.lock()
        if revision == resolvedRevision {
            if fonts.count > 64 { fonts.removeAll() }
            fonts[key] = made
        }
        lock.unlock()
        return made
    }

    public static func outline(_ text: String, font: LoomFont, scale: CGFloat) -> (path: CGPath, rect: CGRect)? {
        guard scale > 0 else { return nil }
        let string = LoomTypesetter.Text(text, font: font)
        let advance = string.size.width
        let line = string.line
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            let ctFont = runFont as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                guard let glyphPath = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) else { continue }
                let transform = outlineTransform(at: LoomPoint(positions[i]), advance: advance)
                path.addPath(glyphPath, transform: transform.cgAffineTransform)
            }
        }
        guard !path.isEmpty else { return nil }
        return (path, outlineRect(LoomRect(path.boundingBoxOfPath), scale: scale).cgRect)
    }

    static let linesLimit = 16_384

    public static func containerSize(_ text: String, font: LoomFont, width: CGFloat) -> CGSize {
        LoomTypesetter.Text(text, font: font).containerSize(width: width)
    }

    static func containerValue(_ text: String, font: Value, maxWidth: Value?, fonts: LoomTextFontProvider? = nil) -> Value {
        guard text.utf16.count <= linesLimit else { return .null }
        let spec = fontKey(font)
        let key = MeasureKey(text: text, font: spec, width: width(maxWidth), lineLimit: 0, exact: true, styleFont: styleKey(spec, fonts: fonts))
        lock.lock()
        let cached = containers[key]
        let version = revision
        lock.unlock()
        if let cached { return cached }
        let size = LoomTypesetter.Text(text, font: self.font(spec, fonts: fonts), kern: spec.kern).containerSize(width: key.width)
        let value: Value = .list([.double(size.width), .double(size.height)])
        lock.lock()
        if version == revision, text.utf8.count <= 1024 {
            if containers.count >= cacheLimit { containers.removeAll(keepingCapacity: true) }
            containers[key] = value
        }
        lock.unlock()
        return value
    }

    static func frameValues(_ source: Value, font: Value, maxWidth: Value?, lineLimit: Value?, fonts: LoomTextFontProvider? = nil) -> Value {
        let spec = fontKey(font)
        let limit = self.lineLimit(lineLimit)
        let spans = source.asList
        let text = spans == nil ? source.text : ""
        guard text.utf16.count <= linesLimit, (spans?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        let style = spans.map { spanStyleIdentity($0, base: font, fonts: fonts) } ?? styleKey(spec, fonts: fonts)
        let key = MeasureKey(text: text, font: spec, width: width(maxWidth), lineLimit: limit ?? 0, exact: false, spans: spans == nil ? .null : source, styleFont: style)
        lock.lock()
        let cached = frames[key]
        let version = revision
        lock.unlock()
        if let cached { return cached }
        let shaped: Shaped?
        let cacheable: Bool
        if let spans {
            guard let string = attributed(spans, font: font, fonts: fonts), string.length <= linesLimit else { return .null }
            cacheable = spans.count <= 32 && string.length <= 1024
            shaped = shape(string, maxWidth: key.width, lineLimit: limit, truncation: truncationType(spec.truncation))
        } else {
            cacheable = text.utf8.count <= 1024
            shaped = shape(text, font: self.font(spec, fonts: fonts), kern: spec.kern, maxWidth: key.width, lineLimit: limit, truncation: truncationType(spec.truncation))
        }
        guard let shaped else { return .list([]) }
        let height = shaped.lineHeight
        let spacing = shaped.spacing
        let baseline = height - spacing * 2 + LoomTextBaseline.lift(shaped.font, lineHeight: height, spacing: spacing)
        let result: Value = .list(shaped.lines.enumerated().map { index, line in
            let y = CGFloat(index) * (height + spacing) + baseline
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let rtl = runs.prefix(limit == index + 1 ? runs.count : 1).contains { CTRunGetStatus($0).contains(.rightToLeft) }
            return .record(["y": .double(y), "width": .double(ceil(lineWidth(line))), "height": .double(height), "rtl": .bool(rtl)])
        })
        lock.lock()
        if cacheable, version == revision, shaped.lines.count <= 8 {
            if frames.count >= cacheLimit { frames.removeAll(keepingCapacity: true) }
            frames[key] = result
        }
        lock.unlock()
        return result
    }

    static func lineValues(_ source: Value, font: Value, maxWidth: Value?) -> Value {
        let string: LoomTypesetter.Text
        if case let .list(spans) = source {
            guard let shaped = attributed(spans, font: font) else { return .null }
            string = shaped
        } else {
            let key = fontKey(font)
            string = LoomTypesetter.Text(source.text, font: self.font(key), kern: key.kern)
        }
        guard string.length > 0 else { return .list([]) }
        guard string.length <= linesLimit, let base = string.font else { return .null }
        let baseline = Double(LoomTextBaseline.first(base))
        let breaker = LoomTypesetter.Breaker(string.typesetter, length: string.length), characters = string.string as NSString, width = width(maxWidth)
        var lines: [Value] = []
        var start = 0
        while start < string.length {
            let count = breaker.count(at: start, width: width)
            let line = breaker.line(at: start, count: count)
            let ink = CTLineGetImageBounds(line, nil)
            lines.append(.record([
                "text": .string(characters.substring(with: NSRange(location: start, length: count))), "index": .int(start), "length": .int(count),
                "width": .double(Double(lineWidth(line))), "baseline": .double(baseline),
                "ink": ink.isNull || ink.isEmpty ? .null : .list([.double(Double(ink.minX)), .double(Double(-ink.maxY)), .double(Double(ink.width)), .double(Double(ink.height))]),
            ]))
            start += count
        }
        return .list(lines)
    }

    static let inkLimit = 1024

    static func ink(_ text: String, font value: Value, scale: Value) -> Value {
        guard !text.isEmpty, text.utf16.count <= inkLimit else { return .null }
        let key = fontKey(value)
        let rect: CGRect
        if scale != .null {
            guard let scale = scale.asDouble, scale > 0, scale <= 16, let outline = outline(text, font: font(key), scale: CGFloat(scale)) else { return .null }
            rect = outline.rect
        } else {
            let bounds = CTLineGetBoundsWithOptions(LoomTypesetter.line(text, font: font(key), kern: key.kern), .useGlyphPathBounds)
            rect = CGRect(x: bounds.minX, y: -bounds.maxY, width: bounds.width, height: bounds.height)
        }
        guard !rect.isNull, !rect.isInfinite, rect.width > 0, rect.height > 0 else { return .null }
        return .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    static func fontMetrics(_ value: Value) -> Value {
        let font = self.font(value)
        return .record([
            "ascender": .double(Double(font.ascender)), "descender": .double(Double(font.descender)), "leading": .double(Double(font.leading)),
            "capHeight": .double(Double(font.capHeight)), "xHeight": .double(Double(font.xHeight)),
        ])
    }

    public static func fontWeight(_ name: String) -> LoomFontWeight {
        switch name {
        case "ultraLight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .regular
        }
    }

    public static func glyphCount(_ text: String) -> Int? {
        guard text.utf16.count <= glyphCountLimit else { return nil }
        return CTLineGetGlyphCount(LoomTypesetter.line(text))
    }

    public static func rightToLeft(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf16.count <= glyphCountLimit else { return false }
        let line = LoomTypesetter.line(text)
        guard let run = (CTLineGetGlyphRuns(line) as? [CTRun])?.first else { return false }
        return CTRunGetStatus(run).contains(.rightToLeft)
    }

    static func lineWidth(_ line: CTLine) -> CGFloat {
        LoomTypesetter.lineWidth(line)
    }

    static func markdownSpans(_ text: String, key: FontKey) -> [Value] {
        let parsed = LoomMarkdown.parse(text, bold: key.markdown != LoomMarkdown.linksOnly)
        let source = parsed.string as NSString
        var spans: [Value] = []
        var cursor = 0
        for range in parsed.bold where range.location >= cursor && NSMaxRange(range) <= source.length {
            if range.location > cursor { spans.append(.record(["text": .string(source.substring(with: NSRange(location: cursor, length: range.location - cursor)))])) }
            spans.append(.record(["text": .string(source.substring(with: range)), "weight": .string(key.markdown)]))
            cursor = NSMaxRange(range)
        }
        if cursor < source.length { spans.append(.record(["text": .string(source.substring(from: cursor))])) }
        return spans
    }

    public static func shape(_ text: String, font: LoomFont, kern: CGFloat = 0, maxWidth: CGFloat, lineLimit: Int?, exact: Bool = false, truncation: CTLineTruncationType = .end, endsAtHardBreak: Bool = true) -> Shaped? {
        shape(LoomTypesetter.Text(text, font: font, kern: kern), maxWidth: maxWidth, lineLimit: lineLimit, exact: exact, truncation: truncation, endsAtHardBreak: endsAtHardBreak)
    }

    public static func shape(_ text: LoomTypesetter.Text, maxWidth: CGFloat, lineLimit: Int?, exact: Bool = false, truncation: CTLineTruncationType = .end, endsAtHardBreak: Bool = true) -> Shaped? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0, let font = text.font else { return nil }
        let ellipsis = LoomTypesetter.Text([LoomTypesetter.Run("…", font: font, kern: text.runs.first?.kern ?? 0, token: true)])
        guard let lines = text.lines(maxWidth: maxWidth, lineLimit: lineLimit, truncation: truncation, exact: exact, endsAtHardBreak: endsAtHardBreak, token: { _ in ellipsis.line }) else { return nil }
        return Shaped(lines: lines.lines, width: lines.width, lineHeight: lines.lineHeight, spacing: lines.spacing, font: font)
    }

    public static let spanLimit = 512

    static let spanFontFields = ["size", "weight", "design", "monospaced", "digits", "features", "name", "kern", "style"]

    public static func spanFont(_ span: LoomRecord, base: Value) -> FontKey {
        spanFontKey(span, base: base)
    }

    static func spanRecord(_ item: Value) -> LoomRecord {
        guard case let .record(record) = item else { return LoomRecord() }
        return record
    }

    static func spanFontKey(_ span: LoomRecord, base: Value) -> FontKey {
        var fields: [String: Value] = [:]
        switch base {
        case let .record(r): for (k, v) in r { fields[k] = v }
        case .null: break
        default: fields["size"] = base
        }
        for name in spanFontFields { if let v = span[name], v != .null { fields[name] = v } }
        if let mono = span["mono"], mono != .null { fields["monospaced"] = mono }
        if span["rounded"]?.isTruthy == true { fields["design"] = .string("rounded") }
        switch span["font"] {
        case let .record(r)?: for (k, v) in r { fields[k] = v }
        case let v? where v.asDouble != nil: fields["size"] = v
        default: break
        }
        return fontKey(.record(LoomRecord(fields)))
    }

    public static func attributed(_ spans: [Value], font base: Value, fonts: LoomTextFontProvider? = nil) -> LoomTypesetter.Text? {
        guard spans.count <= spanLimit else { return nil }
        var runs: [LoomTypesetter.Run] = []
        var length = 0
        for item in spans {
            let text = LoomSpans.text(item)
            guard !text.isEmpty else { continue }
            let key = spanFontKey(spanRecord(item), base: base)
            runs.append(LoomTypesetter.Run(text, font: font(key, fonts: fonts), kern: key.kern))
            length += text.utf16.count
            guard length <= 65_536 else { return nil }
        }
        return LoomTypesetter.Text(runs)
    }

    private static func cached(_ key: MeasureKey, measure: () -> [Double]) -> [Double] {
        lock.lock()
        let cached = sizes[key]
        let resolvedRevision = revision
        lock.unlock()
        if let cached { return cached }
        let result = measure()
        lock.lock()
        if revision == resolvedRevision {
            sizes.insert(result, for: key)
        }
        lock.unlock()
        return result
    }

    public static func containerSize(_ text: String, font: Value, fonts: LoomTextFontProvider? = nil) -> Value {
        let spec = fontKey(font)
        let key = MeasureKey(text: text, font: spec, width: 0, lineLimit: 0, exact: true, mode: .container, styleFont: styleKey(spec, fonts: fonts))
        let size = cached(key) {
            let bounds = LoomTypesetter.Text(text, font: self.font(spec, fonts: fonts), kern: spec.kern).layoutSize
            return [Double(bounds.width), Double(bounds.height)]
        }
        return .list([.double(size[0]), .double(size[1])])
    }

    public static func drawingSize(_ text: String, font: Value, fonts: LoomTextFontProvider? = nil) -> Value {
        let spec = fontKey(font)
        let key = MeasureKey(text: text, font: spec, width: 0, lineLimit: 0, exact: true, mode: .drawing, styleFont: styleKey(spec, fonts: fonts))
        let size = cached(key) {
            let size = LoomTypesetter.Text(text, font: self.font(spec, fonts: fonts), kern: spec.kern).size
            return [Double(size.width), Double(size.height)]
        }
        return .list([.double(size[0]), .double(size[1])])
    }

    public static func measure(_ source: Value, font: Value, maxWidth: Value?, lineLimit: Value?, exact: Bool = false, fonts: LoomTextFontProvider? = nil) -> [Double] {
        guard case let .list(spans) = source else { return measure(source.text, font: font, maxWidth: maxWidth, lineLimit: lineLimit, exact: exact, fonts: fonts) }
        let fontKey = self.fontKey(font)
        let key = MeasureKey(text: "", font: fontKey, width: width(maxWidth), lineLimit: self.lineLimit(lineLimit) ?? 0, exact: exact, spans: source, styleFont: fonts == nil ? nil : spanStyleIdentity(spans, base: font, fonts: fonts))
        return cached(key) {
            var result: [Double] = [0, 0, 0]
            if let string = attributed(spans, font: font, fonts: fonts), let shaped = shape(string, maxWidth: key.width, lineLimit: key.lineLimit == 0 ? nil : key.lineLimit, exact: exact, truncation: truncationType(fontKey.truncation), endsAtHardBreak: false) {
                result = [Double(shaped.width), Double(shaped.height), Double(shaped.lines.count)]
            }
            return result
        }
    }

    public static func measure(_ text: String, font: Value, maxWidth: Value?, lineLimit: Value?, exact: Bool = false, fonts: LoomTextFontProvider? = nil) -> [Double] {
        let fontKey = self.fontKey(font)
        let key = MeasureKey(text: text, font: fontKey, width: width(maxWidth), lineLimit: self.lineLimit(lineLimit) ?? 0, exact: exact, styleFont: styleKey(fontKey, fonts: fonts))
        return cached(key) {
            let result: [Double]
            let limit = key.lineLimit == 0 ? nil : key.lineLimit
            let truncation = truncationType(key.font.truncation)
            let shapedText = key.font.markdown.isEmpty
                ? shape(text, font: self.font(key.font, fonts: fonts), kern: key.font.kern, maxWidth: key.width, lineLimit: limit, exact: exact, truncation: truncation, endsAtHardBreak: false)
                : attributed(markdownSpans(text, key: key.font), font: font, fonts: fonts).flatMap { shape($0, maxWidth: key.width, lineLimit: limit, exact: exact, truncation: truncation, endsAtHardBreak: false) }
            if let shaped = shapedText {
                result = [Double(shaped.width), Double(shaped.height), Double(shaped.lines.count)]
            } else {
                result = [0, 0, 0]
            }
            return result
        }
    }

    public struct Cluster: Equatable {
        public let text: String
        public let location: Int
        public let length: Int
        public let line: Int
        public let x: CGFloat
        public let caret: CGFloat
        public var caretEnd: CGFloat = 0
        public let advance: CGFloat
        public let top: CGFloat
        public let baseline: CGFloat
        public let token: Bool
        public let fontName: String
        public let fontSize: CGFloat
        public let glyphs: Int
        public let glyphIndex: Int
        public var lineAscent: CGFloat = 0
        public var lineDescent: CGFloat = 0
    }

    public static func clusters(_ text: String, font: LoomFont, kern: CGFloat = 0, maxWidth: CGFloat, lineLimit: Int?, truncation: CTLineTruncationType = .end) -> [Cluster] {
        clusters(LoomTypesetter.Text(text, font: font, kern: kern), maxWidth: maxWidth, lineLimit: lineLimit, truncation: truncation)
    }

    public static func clusters(_ text: LoomTypesetter.Text, maxWidth: CGFloat, lineLimit: Int?, truncation: CTLineTruncationType = .end) -> [Cluster] {
        guard let shaped = shape(text, maxWidth: maxWidth, lineLimit: lineLimit, truncation: truncation) else { return [] }
        let font = shaped.font
        let string = text.string as NSString
        var out: [Cluster] = []
        for (li, line) in shaped.lines.enumerated() {
            let top = CGFloat(li) * (shaped.lineHeight + shaped.spacing)
            let baseline = top + shaped.lineHeight - shaped.spacing * 2 + LoomTextBaseline.lift(font, lineHeight: shaped.lineHeight, spacing: shaped.spacing)
            var lineAscent: CGFloat = 0
            var lineDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &lineAscent, &lineDescent, nil)
            var lineGlyphs = 0
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let n = CTRunGetGlyphCount(run)
                guard n > 0 else { continue }
                let firstGlyph = lineGlyphs
                lineGlyphs += n
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let token = LoomTypesetter.Text.isToken(run)
                let runFont = attributes[kCTFontAttributeName as String].map { $0 as! CTFont }
                let fontName = runFont.map { CTFontCopyPostScriptName($0) as String } ?? font.fontName
                let fontSize = runFont.map { CTFontGetSize($0) } ?? font.pointSize
                let runRange = CTRunGetStringRange(run)
                var indices = [CFIndex](repeating: 0, count: n)
                var positions = [CGPoint](repeating: .zero, count: n)
                var advances = [CGSize](repeating: .zero, count: n)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
                let groups = token ? [LoomGlyphGroup(location: -1, glyphs: 0..<n)] : Array(LoomGlyphGroups(indices, in: string))
                let ranges = LoomGlyphGroup.ranges(of: groups, runEnd: runRange.location + runRange.length, in: string)
                for (group, range) in zip(groups, ranges) {
                    let extent = LoomLineExtent(of: group.glyphs, positions: positions, advances: advances)
                    let x = extent.minX, advance = max(0, extent.maxX - extent.minX), glyphIndex = firstGlyph + group.glyphs.lowerBound
                    if group.location < 0 {
                        var token = Cluster(text: "…", location: -1, length: 0, line: li, x: x, caret: x, advance: advance, top: top, baseline: baseline, token: true, fontName: fontName, fontSize: fontSize, glyphs: group.glyphs.count, glyphIndex: glyphIndex)
                        token.caretEnd = x + advance
                        token.lineAscent = lineAscent
                        token.lineDescent = lineDescent
                        out.append(token)
                        continue
                    }
                    var cluster = Cluster(text: string.substring(with: range), location: range.location, length: range.length, line: li, x: x, caret: CTLineGetOffsetForStringIndex(line, range.location, nil), advance: advance, top: top, baseline: baseline, token: false, fontName: fontName, fontSize: fontSize, glyphs: group.glyphs.count, glyphIndex: glyphIndex)
                    cluster.caretEnd = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
                    cluster.lineAscent = lineAscent
                    cluster.lineDescent = lineDescent
                    out.append(cluster)
                }
            }
        }
        return out
    }

    private static let clusterShape = LoomShape.builder([
        "baseline", "caret", "caretEnd", "font", "glyphIndex", "glyphs", "index", "length", "line",
        "lineAscent", "lineDescent", "size", "text", "top", "truncation", "width", "x",
    ])

    public static func clusterValues(_ source: Value, font: Value, maxWidth: Value?, lineLimit: Value?, fonts: LoomTextFontProvider? = nil) -> Value {
        let list: [Cluster]
        let truncation = truncationType(fontKey(font).truncation)
        if case let .list(spans) = source {
            guard let string = attributed(spans, font: font, fonts: fonts) else { return .null }
            list = clusters(string, maxWidth: width(maxWidth), lineLimit: self.lineLimit(lineLimit), truncation: truncation)
        } else {
            let key = fontKey(font)
            list = clusters(source.text, font: self.font(key, fonts: fonts), kern: key.kern, maxWidth: width(maxWidth), lineLimit: self.lineLimit(lineLimit), truncation: truncation)
        }
        guard list.count <= 4096 else { return .null }
        return .list(list.map { c in
            clusterShape.make(
                .double(Double(c.baseline)), .double(Double(c.caret)), .double(Double(c.caretEnd)), .string(c.fontName),
                .int(c.glyphIndex), .int(c.glyphs), .int(c.location), .int(c.length), .int(c.line),
                .double(Double(c.lineAscent)), .double(Double(c.lineDescent)), .double(Double(c.fontSize)),
                .string(c.text), .double(Double(c.top)), .bool(c.token), .double(Double(c.advance)), .double(Double(c.x))
            )
        })
    }

    static func spanStyleIdentity(_ spans: [Value], base: Value, fonts: LoomTextFontProvider?) -> StyleKey? {
        var names: [String] = []
        for item in spans.prefix(spanLimit) {
            let key = spanFontKey(spanRecord(item), base: base)
            guard let style = styleKey(key, fonts: fonts) else { continue }
            names.append("\(style.name)@\(style.size)")
        }
        return names.isEmpty ? nil : StyleKey(name: names.joined(separator: "|"), size: 0)
    }

    static func rendererMeasure(_ source: Value, font: Value, maxWidth: Value?, lineLimit: Value?, layout: LoomSpanTextLayout?) -> [Double]? {
        guard let layout, case let .record(record) = font, record["rendered"]?.isTruthy == true, case .list = source, !LoomSpans.plainText(source).isEmpty, let style = rendererStyle(font),
              let shaped = layout.loomSpanTextSize(source, style: style, maxWidth: width(maxWidth), lineLimit: self.lineLimit(lineLimit)) else { return nil }
        return [Double(shaped.size.width), Double(shaped.size.height), Double(shaped.lines)]
    }

    static func value(_ size: [Double]) -> Value {
        .list([.double(size[0]), .double(size[1]), .int(Int(size[2]))])
    }
    #endif
}
