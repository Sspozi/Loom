import Foundation

public struct LoomRun: Hashable {
    @usableFromInline final class QuoteBox: Hashable {
        @usableFromInline var value: LoomQuote
        @usableFromInline init(_ value: LoomQuote) { self.value = value }
        @usableFromInline static func == (a: QuoteBox, b: QuoteBox) -> Bool { a === b || a.value == b.value }
        @usableFromInline func hash(into h: inout Hasher) { h.combine(value) }
    }

    @usableFromInline final class Rare: Hashable {
        @usableFromInline var customWeight: String? = nil
        @usableFromInline var color: ColorRef? = nil
        @usableFromInline var background: ColorRef? = nil
        @usableFromInline var link: String? = nil
        @usableFromInline var emoji: String? = nil
        @usableFromInline var image: String? = nil
        @usableFromInline var quote: QuoteBox? = nil
        @usableFromInline var backgroundPadding: Double? = nil
        @usableFromInline var style: String? = nil
        @usableFromInline var fontName: String? = nil
        @usableFromInline var kern: Double? = nil

        @usableFromInline init() {}
        @usableFromInline init(copy o: Rare) {
            customWeight = o.customWeight
            color = o.color
            background = o.background
            link = o.link
            emoji = o.emoji
            image = o.image
            quote = o.quote
            backgroundPadding = o.backgroundPadding
            style = o.style
            fontName = o.fontName
            kern = o.kern
        }

        @usableFromInline var isDefault: Bool {
            customWeight == nil && color == nil && background == nil && link == nil && emoji == nil && image == nil && quote == nil && backgroundPadding == nil && style == nil && fontName == nil && kern == nil
        }

        private static func sameLink(_ a: String?, _ b: String?) -> Bool {
            switch (a, b) {
            case let (a?, b?): return LoomText.identical(a, b)
            case (nil, nil): return true
            default: return false
            }
        }

        @usableFromInline static func == (a: Rare, b: Rare) -> Bool {
            a === b || (a.customWeight == b.customWeight && a.color == b.color && a.background == b.background && sameLink(a.link, b.link) && a.emoji == b.emoji && a.image == b.image && a.quote == b.quote && a.backgroundPadding == b.backgroundPadding && a.style == b.style && a.fontName == b.fontName && a.kern == b.kern)
        }

        @usableFromInline func hash(into h: inout Hasher) {
            h.combine(customWeight)
            h.combine(color)
            h.combine(background)
            h.combine(link?.utf8.count)
            if let link { for byte in link.utf8 { h.combine(byte) } }
            h.combine(emoji)
            h.combine(image)
            h.combine(quote)
            h.combine(backgroundPadding)
            h.combine(style)
            h.combine(fontName)
            h.combine(kern)
        }
    }

    private static let bitItalic: UInt32 = 1 << 0
    private static let bitMono: UInt32 = 1 << 1
    private static let bitRounded: UInt32 = 1 << 2
    private static let bitBadge: UInt32 = 1 << 3
    private static let bitBlock: UInt32 = 1 << 4
    private static let bitStrike: UInt32 = 1 << 5
    private static let bitUnderline: UInt32 = 1 << 6
    private static let bitCode: UInt32 = 1 << 7
    private static let bitSpoiler: UInt32 = 1 << 8
    private static let bitRGBAColor: UInt32 = 1 << 9
    private static let bitHasSize: UInt32 = 1 << 10
    private static let bitPill: UInt32 = 1 << 11
    private static let weightShift: UInt32 = 12
    private static let weightMask: UInt32 = 0xF << 12

    private var _location: Int32
    private var _length: Int32
    @usableFromInline var flags: UInt32 = 0
    @usableFromInline var rgbaColor: UInt32 = 0
    @usableFromInline var sizeRaw: Double = 0
    @usableFromInline var rare: Rare? = nil

    public var location: Int {
        get { Int(_location) }
        set { _location = Int32(clamping: newValue) }
    }

    public var length: Int {
        get { Int(_length) }
        set { _length = Int32(clamping: newValue) }
    }

    @inline(__always)
    private mutating func mutateRare(_ f: (Rare) -> Void) {
        guard rare != nil else {
            let fresh = Rare()
            rare = fresh
            f(fresh)
            return
        }
        if !isKnownUniquelyReferenced(&rare), let existing = rare {
            let copy = Rare(copy: existing)
            rare = copy
            f(copy)
            return
        }
        if let existing = rare {
            f(existing)
        }
    }

    @inline(__always)
    private mutating func setFlag(_ bit: UInt32, _ value: Bool) {
        if value { flags |= bit } else { flags &= ~bit }
    }

    public var weight: String? {
        get {
            switch (flags & Self.weightMask) >> Self.weightShift {
            case 0: return nil
            case 1: return "regular"
            case 2: return "medium"
            case 3: return "semibold"
            case 4: return "bold"
            case 5: return "heavy"
            case 6: return "black"
            case 7: return "light"
            case 8: return "thin"
            case 9: return "ultralight"
            default: return rare?.customWeight
            }
        }
        set {
            guard let v = newValue else {
                flags &= ~Self.weightMask
                if rare?.customWeight != nil { mutateRare { $0.customWeight = nil } }
                return
            }
            let code: UInt32
            switch v {
            case "regular": code = 1
            case "medium": code = 2
            case "semibold": code = 3
            case "bold": code = 4
            case "heavy": code = 5
            case "black": code = 6
            case "light": code = 7
            case "thin": code = 8
            case "ultralight": code = 9
            default: code = 15
            }
            flags = (flags & ~Self.weightMask) | (code << Self.weightShift)
            if code == 15 {
                mutateRare { $0.customWeight = v }
            } else if rare?.customWeight != nil {
                mutateRare { $0.customWeight = nil }
            }
        }
    }
    public var italic: Bool {
        get { flags & Self.bitItalic != 0 }
        set { setFlag(Self.bitItalic, newValue) }
    }
    public var mono: Bool {
        get { flags & Self.bitMono != 0 }
        set { setFlag(Self.bitMono, newValue) }
    }
    public var rounded: Bool {
        get { flags & Self.bitRounded != 0 }
        set { setFlag(Self.bitRounded, newValue) }
    }
    public var size: Double? {
        get { flags & Self.bitHasSize != 0 ? sizeRaw : nil }
        set {
            if let v = newValue {
                sizeRaw = v == 0 ? 0 : v
                flags |= Self.bitHasSize
            } else {
                sizeRaw = 0
                flags &= ~Self.bitHasSize
            }
        }
    }
    public var color: ColorRef? {
        get {
            if flags & Self.bitRGBAColor != 0 { return .rgba(rgbaColor) }
            return rare?.color
        }
        set {
            if case let .rgba(v)? = newValue {
                flags |= Self.bitRGBAColor
                rgbaColor = v
                if rare?.color != nil { mutateRare { $0.color = nil } }
            } else {
                flags &= ~Self.bitRGBAColor
                rgbaColor = 0
                if newValue == nil && rare == nil { return }
                mutateRare { $0.color = newValue }
            }
        }
    }
    public var background: ColorRef? {
        get { rare?.background }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.background = newValue } }
    }
    public var backgroundPadding: Double? {
        get { rare?.backgroundPadding }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.backgroundPadding = newValue } }
    }
    public var fontName: String? {
        get { rare?.fontName }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.fontName = newValue } }
    }
    public var kern: Double? {
        get { rare?.kern }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.kern = newValue } }
    }
    public var badge: Bool {
        get { flags & Self.bitBadge != 0 }
        set { setFlag(Self.bitBadge, newValue) }
    }
    public var block: Bool {
        get { flags & Self.bitBlock != 0 }
        set { setFlag(Self.bitBlock, newValue) }
    }
    public var pill: Bool {
        get { flags & Self.bitPill != 0 }
        set { setFlag(Self.bitPill, newValue) }
    }
    public var strike: Bool {
        get { flags & Self.bitStrike != 0 }
        set { setFlag(Self.bitStrike, newValue) }
    }
    public var underline: Bool {
        get { flags & Self.bitUnderline != 0 }
        set { setFlag(Self.bitUnderline, newValue) }
    }
    public var link: String? {
        get { rare?.link }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.link = newValue } }
    }
    public var code: Bool {
        get { flags & Self.bitCode != 0 }
        set { setFlag(Self.bitCode, newValue) }
    }
    public var spoiler: Bool {
        get { flags & Self.bitSpoiler != 0 }
        set { setFlag(Self.bitSpoiler, newValue) }
    }
    public var emoji: String? {
        get { rare?.emoji }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.emoji = newValue } }
    }
    public var image: String? {
        get { rare?.image }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.image = newValue } }
    }
    public var style: String? {
        get { rare?.style }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.style = newValue } }
    }
    public var quote: LoomQuote? {
        get { rare?.quote?.value }
        set {
            if newValue == nil && rare == nil { return }
            mutateRare { $0.quote = newValue.map(QuoteBox.init) }
        }
    }

    public init(location: Int, length: Int) {
        self._location = Int32(clamping: location)
        self._length = Int32(clamping: length)
    }

    public var range: NSRange { NSRange(location: Int(_location), length: Int(_length)) }

    public var isPlain: Bool {
        flags == 0 && (rare?.isDefault ?? true)
    }

    private static func sameRare(_ a: Rare?, _ b: Rare?) -> Bool {
        if a === b { return true }
        switch (a, b) {
        case let (x?, y?): return x == y
        case let (x?, nil): return x.isDefault
        case let (nil, y?): return y.isDefault
        case (nil, nil): return true
        }
    }

    var attributeBytes: Int {
        guard let rare else { return 0 }
        var bytes = 0
        func add(_ text: String?) { bytes += text?.utf8.count ?? 0 }
        add(rare.customWeight)
        add(rare.link)
        add(rare.emoji)
        add(rare.image)
        add(rare.style)
        add(rare.fontName)
        if let quote = rare.quote?.value {
            add(quote.id)
            add(quote.icon)
            add(quote.header)
            add(quote.link)
        }
        return bytes
    }

    func sameStyle(_ o: LoomRun) -> Bool {
        flags == o.flags && sizeRaw == o.sizeRaw && rgbaColor == o.rgbaColor && LoomRun.sameRare(rare, o.rare)
    }

    public static func == (a: LoomRun, b: LoomRun) -> Bool {
        a._location == b._location && a._length == b._length && a.flags == b.flags && a.sizeRaw == b.sizeRaw && a.rgbaColor == b.rgbaColor && LoomRun.sameRare(a.rare, b.rare)
    }

    public func hash(into h: inout Hasher) {
        h.combine(_location)
        h.combine(_length)
        h.combine(flags)
        h.combine(sizeRaw)
        h.combine(rgbaColor)
        if let r = rare, !r.isDefault { h.combine(r) }
    }
}

public struct LoomQuote: Hashable {
    public var id: String
    public var color: ColorRef
    public var secondary: ColorRef? = nil
    public var tertiary: ColorRef? = nil
    public var icon: String? = nil
    public var space: Double = 4
    public var code = false
    public var header: String? = nil
    public var link: String? = nil
    public var collapsible = false

    public init(id: String, color: ColorRef) {
        self.id = id
        self.color = color
    }

    public static func parse(_ v: Value?) -> LoomQuote? {
        guard case let .record(r)? = v else { return nil }
        var q = LoomQuote(id: r["id"].map { $0.text } ?? "", color: r["color"].flatMap { ColorRef($0) } ?? .token("accent"))
        q.secondary = r["secondary"].flatMap { $0 == .null ? nil : ColorRef($0) }
        q.tertiary = r["tertiary"].flatMap { $0 == .null ? nil : ColorRef($0) }
        if let i = r["icon"], i != .null, !i.text.isEmpty { q.icon = i.text }
        if let sp = r["space"]?.asDouble, sp.isFinite { q.space = Swift.max(0, Swift.min(40, sp)) }
        q.code = r["code"]?.isTruthy == true
        if let h = r["header"], h != .null { q.header = String(h.text.prefix(256)) }
        if let l = r["link"], l != .null, !l.text.isEmpty { q.link = l.text }
        q.collapsible = r["collapsible"]?.isTruthy == true
        return q
    }
}

public struct LoomRichText: Hashable {
    public var string: String
    public var runs: [LoomRun]

    public init(string: String, runs: [LoomRun]) {
        self.string = string
        self.runs = runs
    }

    public func slice(_ range: NSRange) -> LoomRichText? {
        let source = string as NSString
        guard range.location >= 0, range.location <= source.length, range.length > 0,
              range.length <= source.length - range.location, source.rangeOfComposedCharacterSequences(for: range) == range else { return nil }
        let selected = runs.compactMap { run -> LoomRun? in
            guard run.location >= 0, run.length > 0 else { return nil }
            let intersection = NSIntersectionRange(range, run.range)
            guard intersection.length > 0 else { return nil }
            var part = run
            part.location = intersection.location - range.location
            part.length = intersection.length
            return part
        }
        return LoomRichText(string: source.substring(with: range), runs: selected)
    }

    public var links: [(range: NSRange, target: String)] {
        let length = string.utf16.count
        var links: [(range: NSRange, target: String)] = []
        for run in runs {
            guard let target = run.link, run.location >= 0, run.length > 0, run.length <= length - run.location else { continue }
            LoomMarkdown.appendLink(target, range: run.range, to: &links)
        }
        return links
    }

    public var emojis: [(range: NSRange, id: String)] {
        runs.compactMap { r in r.emoji.map { (r.range, $0) } }
    }

    public var images: [(range: NSRange, name: String)] {
        runs.compactMap { r in r.image.map { (r.range, $0) } }
    }

    public var quotes: [(range: NSRange, quote: LoomQuote)] {
        var out: [(range: NSRange, quote: LoomQuote)] = []
        for r in runs {
            guard let q = r.quote else { continue }
            if let last = out.last, last.quote == q, NSMaxRange(last.range) == r.location { out[out.count - 1].range.length += r.length } else { out.append((r.range, q)) }
        }
        return out
    }

    public var spoilers: [NSRange] {
        var out: [NSRange] = []
        for r in runs where r.spoiler {
            if let last = out.last, NSMaxRange(last) == r.location { out[out.count - 1].length += r.length } else { out.append(r.range) }
        }
        return out
    }
}

public final class LoomParsedSpans: Hashable {
    public let string: String
    private let storedRuns: [LoomRun]?
    private let flags: UInt8
    public let cachedHash: Int

    private static let flagEmoji: UInt8 = 1 << 0
    private static let flagSpoiler: UInt8 = 1 << 1
    private static let flagUnderline: UInt8 = 1 << 2
    private static let flagPlain: UInt8 = 1 << 3
    private static let flagEmpty: UInt8 = 1 << 4

    public static let empty = LoomParsedSpans(plain: "")

    public init(plain string: String) {
        self.string = string
        self.storedRuns = nil
        let empty = string.isEmpty
        self.flags = Self.flagPlain | (empty ? Self.flagEmpty : 0)
        var h = Hasher()
        h.combine(string)
        h.combine(empty ? 0 : 1)
        self.cachedHash = h.finalize()
    }

    public init(_ rich: LoomRichText) {
        self.string = rich.string
        if rich.runs.isEmpty {
            self.storedRuns = nil
            self.flags = Self.flagPlain | Self.flagEmpty
            var h = Hasher()
            h.combine(rich.string)
            h.combine(0)
            self.cachedHash = h.finalize()
            return
        }
        if rich.runs.count == 1, rich.runs[0].isPlain, rich.runs[0].location == 0, rich.runs[0].length == rich.string.utf16.count {
            self.storedRuns = nil
            self.flags = Self.flagPlain
            var h = Hasher()
            h.combine(rich.string)
            h.combine(1)
            self.cachedHash = h.finalize()
            return
        }
        self.storedRuns = rich.runs
        var f: UInt8 = 0
        for r in rich.runs {
            if r.emoji != nil { f |= Self.flagEmoji }
            if r.spoiler { f |= Self.flagSpoiler }
            if r.underline { f |= Self.flagUnderline }
        }
        self.flags = f
        var h = Hasher()
        h.combine(rich.string)
        h.combine(rich.runs)
        self.cachedHash = h.finalize()
    }

    public var isPlain: Bool { flags & Self.flagPlain != 0 }
    public var isEmpty: Bool { flags & Self.flagEmpty != 0 }
    public var hasEmoji: Bool { flags & Self.flagEmoji != 0 }
    public var hasSpoiler: Bool { flags & Self.flagSpoiler != 0 }
    public var hasUnderline: Bool { flags & Self.flagUnderline != 0 }
    public var count: Int { storedRuns?.count ?? (isEmpty ? 0 : 1) }

    public var rich: LoomRichText {
        if let runs = storedRuns { return LoomRichText(string: string, runs: runs) }
        if isEmpty { return LoomRichText(string: string, runs: []) }
        return LoomRichText(string: string, runs: [LoomRun(location: 0, length: string.utf16.count)])
    }

    public func asValueList() -> Value {
        if isEmpty { return .list([]) }
        if storedRuns == nil { return .list([.record(["text": .string(string)])]) }
        let rich = self.rich
        let ns = rich.string as NSString
        var items: [Value] = []
        items.reserveCapacity(rich.runs.count)
        for run in rich.runs where NSMaxRange(run.range) <= ns.length {
            var d: [String: Value] = ["text": .string(ns.substring(with: run.range))]
            if let w = run.weight { d["weight"] = .string(w) }
            if run.italic { d["italic"] = .bool(true) }
            if run.mono { d["mono"] = .bool(true) }
            if run.rounded { d["rounded"] = .bool(true) }
            if run.code { d["code"] = .bool(true) }
            if let s = run.size { d["size"] = .double(s) }
            if let c = run.color { d["color"] = .string(c.string) }
            if let bg = run.background { d["background"] = .string(bg.string) }
            if let pad = run.backgroundPadding { d["backgroundPadding"] = .double(pad) }
            if let name = run.fontName { d["name"] = .string(name) }
            if let kern = run.kern { d["kern"] = .double(kern) }
            if run.badge { d["badge"] = .bool(true) }
            if run.block { d["block"] = .bool(true) }
            if run.pill { d["pill"] = .bool(true) }
            if run.strike { d["strike"] = .bool(true) }
            if run.underline { d["underline"] = .bool(true) }
            if let l = run.link { d["link"] = .string(l) }
            if run.spoiler { d["spoiler"] = .bool(true) }
            if let e = run.emoji { d["emoji"] = .string(e) }
            if let i = run.image { d["image"] = .string(i) }
            if let st = run.style { d["style"] = .string(st) }
            if let q = run.quote {
                var qr: [String: Value] = ["id": .string(q.id), "color": .string(q.color.string), "space": .double(q.space)]
                if let s = q.secondary { qr["secondary"] = .string(s.string) }
                if let t = q.tertiary { qr["tertiary"] = .string(t.string) }
                if let icon = q.icon { qr["icon"] = .string(icon) }
                if q.code { qr["code"] = .bool(true) }
                if q.collapsible { qr["collapsible"] = .bool(true) }
                if let header = q.header { qr["header"] = .string(header) }
                if let link = q.link { qr["link"] = .string(link) }
                d["quote"] = .record(qr)
            }
            items.append(.record(d))
        }
        return .list(items)
    }

    public static func == (a: LoomParsedSpans, b: LoomParsedSpans) -> Bool {
        if a === b { return true }
        guard a.cachedHash == b.cachedHash && a.flags == b.flags && a.string == b.string else { return false }
        return a.storedRuns == b.storedRuns
    }

    public func hash(into h: inout Hasher) {
        h.combine(cachedHash)
    }
}

public enum LoomSpans {
    public static let maxSpans = 512

    public static func hasSpoiler(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasSpoiler }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, r["spoiler"]?.isTruthy == true { return true }
        }
        return false
    }

    public static func hasEmoji(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasEmoji }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, let e = r["emoji"], e != .null { return true }
        }
        return false
    }

    public static func hasUnderline(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasUnderline }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, r["underline"]?.isTruthy == true { return true }
        }
        return false
    }

    public static func plainText(_ v: Value) -> String {
        if case let .spans(s) = v { return s.string }
        guard case let .list(items) = v else { return "" }
        if items.count == 1 { return text(items[0]) }
        var out = ""
        for item in items.prefix(maxSpans) { out += text(item) }
        return out
    }

    static func text(_ item: Value) -> String {
        switch item {
        case let .record(r): return r["text"]?.text ?? ""
        case .null: return ""
        default: return item.text
        }
    }

    public static func parse(_ spans: Value, markdown: String, boldInk: ColorRef?, linkWeight: String = "") -> LoomRichText {
        let parsed = LoomSpans.parse(spans)
        guard !markdown.isEmpty else { return parsed }
        let rich = markdown == LoomRichMarkdown.mode
        let bold = markdown != LoomMarkdown.linksOnly
        guard LoomMarkdown.mayHoldMarkers(parsed.string, rich: rich, bold: bold) else { return parsed }
        let singleFull = parsed.runs.count == 1 && parsed.runs[0].location == 0 && parsed.runs[0].length == parsed.string.utf16.count
        let ns: NSString? = singleFull ? nil : (parsed.string as NSString)
        guard parsed.runs.contains(where: { r in
            let t = singleFull ? parsed.string : ns!.substring(with: r.range)
            guard rich else { return LoomMarkdown.needsParsing(t, bold: bold) }
            return LoomRichMarkdown.hasMarker(t)
        }) else { return parsed }
        var string = ""
        var runs: [LoomRun] = []
        var location = 0
        func append(_ text: String, _ base: LoomRun, _ inner: LoomRun?) {
            let n = text.utf16.count
            guard n > 0 else { return }
            var run = base
            run.location = location
            run.length = n
            if let inner = inner {
                if let w = inner.weight { run.weight = w }
                if inner.italic { run.italic = true }
                if inner.strike { run.strike = true }
                if inner.spoiler { run.spoiler = true }
                if inner.code { run.code = true; run.mono = true; run.background = run.background ?? inner.background }
                if let l = inner.link { run.link = l }
                if inner.weight != nil, run.link == nil, let ink = boldInk { run.color = ink }
            }
            string += text
            location += n
            runs.append(run)
        }
        for base in parsed.runs {
            let t = singleFull ? parsed.string : ns!.substring(with: base.range)
            if rich {
                if !LoomRichMarkdown.hasMarker(t) {
                    append(t, base, nil)
                } else {
                    let md = LoomRichMarkdown.parse(t)
                    if md.runs.count == 1, md.runs[0].location == 0, md.runs[0].length == md.string.utf16.count {
                        append(md.string, base, md.runs[0])
                    } else {
                        let inner = md.string as NSString
                        for r in md.runs where NSMaxRange(r.range) <= inner.length { append(inner.substring(with: r.range), base, r) }
                    }
                }
            } else if LoomMarkdown.needsParsing(t, bold: bold) {
                let md = LoomMarkdown.parse(t, bold: bold)
                let inner = md.string as NSString
                var marks = [LoomRun?](repeating: nil, count: inner.length)
                for r in md.bold { for i in r.location..<min(NSMaxRange(r), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.weight = markdown; marks[i] = m } }
                for l in md.links { for i in l.range.location..<min(NSMaxRange(l.range), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.link = l.target; if !linkWeight.isEmpty { m.weight = linkWeight }; marks[i] = m } }
                var i = 0
                while i < inner.length {
                    var j = i + 1
                    while j < inner.length, marks[j] == marks[i] { j += 1 }
                    append(inner.substring(with: NSRange(location: i, length: j - i)), base, marks[i])
                    i = j
                }
            } else {
                append(t, base, nil)
            }
        }
        return LoomRichText(string: string, runs: runs)
    }

    public static func parse(_ v: Value) -> LoomRichText {
        if case let .spans(s) = v { return s.rich }
        guard case let .list(items) = v else { return LoomRichText(string: "", runs: []) }
        let limit = Swift.min(items.count, maxSpans)
        guard limit > 0 else { return LoomRichText(string: "", runs: []) }
        var string = ""
        var runs: [LoomRun] = []
        runs.reserveCapacity(limit)
        var location = 0
        for idx in 0..<limit {
            let item = items[idx]
            if case let .record(r) = item {
                let keys = r.shape.keys
                let values = r.values
                var t = ""
                var run = LoomRun(location: location, length: 0)
                var k = 0
                let count = values.count
                while k < count {
                    let key = keys[k]
                    let val = values[k]
                    k += 1
                    switch key {
                    case "text": t = val.text
                    case "weight": if val != .null { run.weight = val.text }
                    case "italic": run.italic = val.isTruthy
                    case "mono": run.mono = val.isTruthy
                    case "rounded": run.rounded = val.isTruthy
                    case "name": if val != .null { let n = val.text; if !n.isEmpty && n.utf8.count <= 128 { run.fontName = n } }
                    case "code": run.code = val.isTruthy
                    case "kern": if let v = val.asDouble, v.isFinite, v != 0 { run.kern = Swift.max(-100, Swift.min(100, v)) }
                    case "size": if let s = val.asDouble, s.isFinite { run.size = Swift.max(1, Swift.min(200, s)) }
                    case "color": run.color = ColorRef.operand(val)
                    case "background": run.background = ColorRef(val)
                    case "backgroundPadding": if let v = val.asDouble, v.isFinite { run.backgroundPadding = Swift.max(0, Swift.min(16, v)) }
                    case "badge": run.badge = val.isTruthy
                    case "block": run.block = val.isTruthy
                    case "pill": run.pill = val.isTruthy
                    case "strike": run.strike = val.isTruthy
                    case "underline": run.underline = val.isTruthy
                    case "link": if val != .null { let l = val.text; if !l.isEmpty { run.link = l } }
                    case "spoiler": run.spoiler = val.isTruthy
                    case "emoji": if val != .null { let e = val.text; if !e.isEmpty { run.emoji = e } }
                    case "image": if val != .null { let i = val.text; if !i.isEmpty { run.image = i } }
                    case "style": if val != .null { let st = val.text; if !st.isEmpty, st.utf8.count <= 64 { run.style = st } }
                    case "quote": run.quote = LoomQuote.parse(val)
                    default: break
                    }
                }
                let n = t.utf16.count
                guard n > 0 else { continue }
                run.length = n
                if location == 0 { string = t } else { string += t }
                location += n
                runs.append(run)
            } else {
                let t = item == .null ? "" : item.text
                let n = t.utf16.count
                guard n > 0 else { continue }
                if location == 0 { string = t } else { string += t }
                runs.append(LoomRun(location: location, length: n))
                location += n
            }
        }
        return LoomRichText(string: string, runs: runs)
    }
}

public enum LoomRichMarkdown {
    public static let mode = "rich"

    public static let codeFill = ColorRef.alpha(.token("secondary"), 0.12)

    public static func parse(_ text: String) -> LoomRichText {
        parse(text, inLinkLabel: false)
    }

    static func hasMarker(_ text: String) -> Bool {
        for byte in text.utf8 {
            switch byte {
            case 42, 126, 96, 91, 92, 124: return true
            default: break
            }
        }
        return false
    }

    private static func parse(_ text: String, inLinkLabel: Bool) -> LoomRichText {
        let star = UInt16(42), tilde = UInt16(126), tick = UInt16(96), open = UInt16(91), backslash = UInt16(92), pipe = UInt16(124)
        var foundMarker = false, hasTick = false, hasOpen = false
        for byte in text.utf8 {
            switch byte {
            case 96: foundMarker = true; hasTick = true
            case 91: foundMarker = true; hasOpen = true
            case 42, 126, 92, 124: foundMarker = true
            default: break
            }
        }
        if !foundMarker {
            let runs = text.isEmpty ? [] : [LoomRun(location: 0, length: text.utf16.count)]
            return LoomRichText(string: text, runs: runs)
        }
        let s = Array(text.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(s.count)
        var runs: [LoomRun] = []
        var searchBudget = min(s.count, 1 << 20) * 8
        var bold = false, strike = false, italic = false, spoiler = false
        var unclosed1 = false, unclosed2 = false
        var ticks: [Int] = []
        if hasTick {
            for idx in s.indices where s[idx] == tick { ticks.append(idx) }
        }
        func codeEnd(at i: Int) -> Int? {
            guard ticks.count > 1 else { return nil }
            var lo = 0, hi = ticks.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if ticks[mid] < i { lo = mid + 1 } else { hi = mid }
            }
            guard lo + 1 < ticks.count, ticks[lo] == i else { return nil }
            let next = ticks[lo + 1]
            return next > i + 1 ? next : nil
        }
        let linkList: [(open: Int, close: Int, end: Int)] = hasOpen ? LoomMarkdown.links(in: s, ignoringCode: true) : []
        func linkAt(_ i: Int) -> (open: Int, close: Int, end: Int)? {
            guard !linkList.isEmpty else { return nil }
            var lo = 0, hi = linkList.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if linkList[mid].open < i { lo = mid + 1 } else { hi = mid }
            }
            guard lo < linkList.count, linkList[lo].open == i else { return nil }
            return linkList[lo]
        }

        func style() -> LoomRun {
            var r = LoomRun(location: out.count, length: 0)
            if bold { r.weight = "bold" }
            r.strike = strike
            r.italic = italic
            r.spoiler = spoiler
            return r
        }
        func emit(_ chars: ArraySlice<UInt16>, _ r: LoomRun) {
            guard !chars.isEmpty else { return }
            var run = r
            run.location = out.count
            run.length = chars.count
            out.append(contentsOf: chars)
            if var last = runs.last, last.sameStyle(run), last.location + last.length == run.location {
                last.length += run.length
                runs[runs.count - 1] = last
            } else {
                runs.append(run)
            }
        }
        func isKeycap(at i: Int) -> Bool {
            guard s[i] == star, i + 1 < s.count else { return false }
            let enclosing = s[i + 1] == 0xFE0F ? i + 2 : i + 1
            return enclosing < s.count && s[enclosing] == 0x20E3
        }
        func pair(_ c: UInt16, at i: Int) -> Bool { i + 1 < s.count && s[i] == c && s[i + 1] == c && !isKeycap(at: i + 1) }
        func isSpace(at i: Int) -> Bool {
            if i < 0 || i >= s.count { return true }
            let u = s[i]
            if u < 0x80 { return u == 32 || (u >= 9 && u <= 13) }
            return Unicode.Scalar(u)?.properties.isWhitespace == true
        }
        func isEscapable(_ unit: UInt16) -> Bool {
            if inLinkLabel { return LoomMarkdown.isASCIIPunctuation(unit) }
            switch unit {
            case star, tilde, tick, open, 93, backslash, 95, pipe: return true
            default: return false
            }
        }
        func find1(_ m0: UInt16, from: Int, closing: Bool = false) -> Int? {
            var j = from
            let limit = s.count - 1
            while searchBudget > 0, j <= limit {
                searchBudget -= 1
                let u = s[j]
                if u == backslash { j += 2; continue }
                if u == tick, let close = codeEnd(at: j) { j = close + 1; continue }
                if u == open, let link = linkAt(j) { j = link.end + 1; continue }
                if closing, pair(star, at: j) { j += 2; continue }
                if u == m0, !isKeycap(at: j), !closing || !isSpace(at: j - 1) { return j }
                j += 1
            }
            return nil
        }
        func find2(_ m0: UInt16, from: Int, closing: Bool = false) -> Int? {
            var j = from
            let limit = s.count - 2
            while searchBudget > 0, j <= limit {
                searchBudget -= 1
                let u = s[j]
                if u == backslash { j += 2; continue }
                if u == tick, let close = codeEnd(at: j) { j = close + 1; continue }
                if u == open, let link = linkAt(j) { j = link.end + 1; continue }
                if u == m0, s[j + 1] == m0, !isKeycap(at: j + 1), !closing || !isSpace(at: j - 1) { return j }
                j += 1
            }
            return nil
        }
        func toggles1(_ m0: UInt16, at i: Int, isOpen: Bool) -> Bool {
            if isOpen { return !isSpace(at: i - 1) }
            guard !isSpace(at: i + 1), !unclosed1 else { return false }
            if find1(m0, from: i + 1, closing: true) != nil { return true }
            unclosed1 = true
            return false
        }
        func toggles2(_ m0: UInt16, at i: Int, isOpen: Bool) -> Bool {
            if isOpen { return !isSpace(at: i - 1) }
            guard !isSpace(at: i + 2), !unclosed2 else { return false }
            if find2(m0, from: i + 2, closing: true) != nil { return true }
            unclosed2 = true
            return false
        }

        var i = 0
        while i < s.count {
            let c = s[i]
            if c == backslash, i + 1 < s.count, isEscapable(s[i + 1]) {
                emit(s[(i + 1)...(i + 1)], style())
                i += 2
                continue
            }
            if c == tick, let close = codeEnd(at: i) {
                var r = style()
                r.mono = true
                r.code = true
                r.background = codeFill
                emit(s[(i + 1)..<close], r)
                i = close + 1
                continue
            }
            if pair(star, at: i) {
                if toggles2(star, at: i, isOpen: bold) { bold.toggle() } else { emit(s[i..<(i + 2)], style()) }
                i += 2
                continue
            }
            if pair(pipe, at: i) {
                if spoiler || find2(pipe, from: i + 2) != nil { spoiler.toggle() } else { emit(s[i..<(i + 2)], style()) }
                i += 2
                continue
            }
            if pair(tilde, at: i) {
                if strike || find2(tilde, from: i + 2) != nil { strike.toggle() } else { emit(s[i..<(i + 2)], style()) }
                i += 2
                continue
            }
            if c == star, !isKeycap(at: i) {
                if toggles1(star, at: i, isOpen: italic) { italic.toggle() } else { emit(s[i...i], style()) }
                i += 1
                continue
            }
            if c == open, let link = linkAt(i) {
                let target = LoomMarkdown.unescape(String(decoding: s[(link.close + 2)..<link.end], as: UTF16.self))
                let label = parse(String(decoding: s[(i + 1)..<link.close], as: UTF16.self), inLinkLabel: true)
                let units = Array(label.string.utf16)
                for inner in label.runs {
                    var r = inner
                    if bold { r.weight = "bold" }
                    r.strike = r.strike || strike
                    r.italic = r.italic || italic
                    r.spoiler = r.spoiler || spoiler
                    r.link = target
                    emit(units[inner.location..<(inner.location + inner.length)], r)
                }
                i = link.end + 1
                continue
            }
            var j = i + 1
            while j < s.count {
                let u = s[j]
                if u == star || u == tilde || u == tick || u == open || u == backslash || (u == pipe && pair(pipe, at: j)) { break }
                j += 1
            }
            emit(s[i..<j], style())
            i = j
        }
        return LoomRichText(string: String(decoding: out, as: UTF16.self), runs: runs)
    }
}
