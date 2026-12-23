import Foundation
import LoomGeometry
import LoomCore

public struct SVGError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { "svg: \(message)" }
}

public enum LoomSVG {
    public static func compile(_ source: String, limits: VectorLimits = .app) throws -> (vector: LoomVector, warnings: [String]) {
        let bytes = Array(source.utf8)
        guard bytes.count <= limits.maxSourceBytes else { throw SVGError(message: "document is larger than \(limits.maxSourceBytes) bytes") }
        var reader = XMLReader(bytes: bytes, maxElements: limits.maxNodes * 4 + 64, maxDepth: limits.maxDepth + 16)
        let root = try reader.parse()
        guard root.name == "svg" else { throw SVGError(message: "the root element is <\(root.name)>, not <svg>") }
        var builder = SVGBuilder(limits: limits)
        try builder.build(root)
        if let problem = builder.c.validate(limits) { throw SVGError(message: problem) }
        return (LoomVector(builder.c), builder.warnings)
    }

    public static func bundleResource(_ name: String) -> String? {
        guard isSafeResourceName(name), let path = Bundle.main.path(forResource: name, ofType: nil) else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    public static func isSafeResourceName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 256 && !name.hasPrefix("/") && !name.contains("..") && !name.contains("\\") && !name.contains(":")
    }

    public static func fileResolver(base: URL) -> (String) -> String? {
        { name in
            guard isSafeResourceName(name) else { return nil }
            return try? String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
        }
    }
}

final class XMLElement {
    let name: String
    var attrs: [String: String]
    var children: [XMLElement] = []
    weak var parent: XMLElement?
    var text = ""

    init(name: String, attrs: [String: String]) {
        self.name = name
        self.attrs = attrs
    }
}

struct XMLReader {
    let bytes: [UInt8]
    let maxElements: Int
    let maxDepth: Int
    var i = 0
    var elements = 0
    var prefixes: Set<Substring> = ["svg"]
    var linkPrefix: Substring = "xlink"

    init(bytes: [UInt8], maxElements: Int, maxDepth: Int) {
        self.bytes = bytes
        self.maxElements = maxElements
        self.maxDepth = maxDepth
    }

    func starts(_ s: String) -> Bool {
        let u = s.utf8
        let count = u.count
        guard i + count <= bytes.count else { return false }
        var pos = i
        for byte in u {
            if bytes[pos] != byte { return false }
            pos += 1
        }
        return true
    }

    mutating func skip(past s: String) throws {
        let u = s.utf8
        let count = u.count
        while i + count <= bytes.count {
            var pos = i
            var match = true
            for byte in u {
                if bytes[pos] != byte { match = false; break }
                pos += 1
            }
            if match { i += count; return }
            i += 1
        }
        throw SVGError(message: "unterminated markup")
    }

    static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0a || b == 0x0d }

    mutating func skipSpace() { while i < bytes.count, XMLReader.isSpace(bytes[i]) { i += 1 } }

    mutating func name() throws -> String {
        let start = i
        while i < bytes.count {
            let b = bytes[i]
            if XMLReader.isSpace(b) || b == UInt8(ascii: "/") || b == UInt8(ascii: ">") || b == UInt8(ascii: "=") { break }
            i += 1
        }
        guard i > start, i - start <= 128 else { throw SVGError(message: "bad name") }
        return String(decoding: bytes[start..<i], as: UTF8.self)
    }

    mutating func parse() throws -> XMLElement {
        let document = XMLElement(name: "#document", attrs: [:])
        var stack = [document]
        while i < bytes.count {
            guard bytes[i] == UInt8(ascii: "<") else {
                let start = i
                while i < bytes.count, bytes[i] != UInt8(ascii: "<") { i += 1 }
                if let parent = stack.last, parent.name == "style" { parent.text += XMLReader.decodeEntities(bytes[start..<i]) }
                continue
            }
            if starts("<!--") {
                i += 4
                try skip(past: "-->")
            } else if starts("<![CDATA[") {
                i += 9
                let start = i
                try skip(past: "]]>")
                if let parent = stack.last, parent.name == "style" { parent.text += String(decoding: bytes[start..<i - 3], as: UTF8.self) }
            } else if starts("<!") {
                var bracket = 0
                while i < bytes.count {
                    let b = bytes[i]
                    i += 1
                    if b == UInt8(ascii: "[") { bracket += 1 }
                    if b == UInt8(ascii: "]") { bracket -= 1 }
                    if b == UInt8(ascii: ">") && bracket <= 0 { break }
                }
            } else if starts("<?") {
                try skip(past: "?>")
            } else if starts("</") {
                i += 2
                let n = try name()
                try skip(past: ">")
                guard stack.count > 1, stack.last?.name == local(n) else { throw SVGError(message: "mismatched </\(n)>") }
                stack.removeLast()
            } else {
                i += 1
                let n = try name()
                var attrs: [String: String] = [:]
                var closed = false
                while true {
                    skipSpace()
                    guard i < bytes.count else { throw SVGError(message: "unterminated <\(n)>") }
                    if bytes[i] == UInt8(ascii: ">") { i += 1; break }
                    if starts("/>") { i += 2; closed = true; break }
                    let key = try name()
                    guard attrs[key] == nil else { throw SVGError(message: "duplicate attribute \(key)") }
                    skipSpace()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: "=") else { throw SVGError(message: "unquoted attribute \(key)") }
                    i += 1
                    skipSpace()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") else { throw SVGError(message: "unquoted attribute \(key)") }
                    let quote = bytes[i]
                    i += 1
                    let start = i
                    while i < bytes.count, bytes[i] != quote { i += 1 }
                    guard i < bytes.count else { throw SVGError(message: "unterminated attribute \(key)") }
                    guard attrs.count < 256 else { throw SVGError(message: "too many attributes") }
                    attrs[key] = XMLReader.decodeEntities(XMLReader.normalizeSpace(bytes[start..<i]))
                    i += 1
                }
                elements += 1
                guard elements <= maxElements else { throw SVGError(message: "more than \(maxElements) elements") }
                declareNamespaces(&attrs)
                let e = XMLElement(name: local(n), attrs: attrs)
                if let parent = stack.last {
                    e.parent = parent
                    parent.children.append(e)
                }
                if !closed {
                    stack.append(e)
                    guard stack.count <= maxDepth else { throw SVGError(message: "elements nested deeper than \(maxDepth)") }
                }
            }
        }
        guard stack.count == 1 else {
            throw SVGError(message: "unclosed <\(stack.last?.name ?? "")>")
        }
        guard let root = document.children.first else { throw SVGError(message: "no root element") }
        return root
    }

    private mutating func declareNamespaces(_ attrs: inout [String: String]) {
        for (key, value) in attrs where key.hasPrefix("xmlns:") {
            if value == "http://www.w3.org/2000/svg" { prefixes.insert(key.dropFirst(6)) }
            if value == "http://www.w3.org/1999/xlink" { linkPrefix = key.dropFirst(6) }
        }
        if linkPrefix != "xlink", let link = attrs["\(linkPrefix):href"] { attrs["xlink:href"] = link }
    }

    func local(_ name: String) -> String {
        guard let colon = name.firstIndex(of: ":"), prefixes.contains(name[..<colon]) else { return name }
        return String(name[name.index(after: colon)...])
    }

    static func normalizeSpace(_ raw: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard raw.contains(where: { $0 != 0x20 && isSpace($0) }) else { return raw }
        return raw.map { isSpace($0) ? 0x20 : $0 }[...]
    }

    static func decodeEntities(_ raw: ArraySlice<UInt8>) -> String {
        guard raw.contains(UInt8(ascii: "&")) else { return String(decoding: raw, as: UTF8.self) }
        let s = String(decoding: raw, as: UTF8.self)
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            guard let semi = after.prefix(12).firstIndex(of: ";") else {
                out += "&"
                rest = after
                continue
            }
            let entity = after[..<semi]
            var replacement: String?
            switch entity {
            case "lt": replacement = "<"
            case "gt": replacement = ">"
            case "amp": replacement = "&"
            case "quot": replacement = "\""
            case "apos": replacement = "'"
            default:
                if entity.hasPrefix("#x") || entity.hasPrefix("#X"), let v = UInt32(entity.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
                else if entity.hasPrefix("#"), let v = UInt32(entity.dropFirst()), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
            }
            if let r = replacement {
                out += r
                rest = after[after.index(after: semi)...]
            } else {
                out += "&"
                rest = after
            }
        }
        out += rest
        return out
    }
}

struct NumberScanner {
    let b: [UInt8]
    var i = 0

    init(_ s: String) { b = Array(s.utf8) }

    var atEnd: Bool { i >= b.count }

    mutating func skipSeparators() {
        while i < b.count, XMLReader.isSpace(b[i]) || b[i] == UInt8(ascii: ",") { i += 1 }
    }

    mutating func skipSpace() {
        while i < b.count, XMLReader.isSpace(b[i]) { i += 1 }
    }

    func isDigit(_ k: Int) -> Bool { k < b.count && b[k] >= 0x30 && b[k] <= 0x39 }

    mutating func number() -> Double? {
        skipSeparators()
        return numberHere()
    }

    mutating func numberHere() -> Double? {
        let start = i
        var k = i
        if k < b.count, b[k] == UInt8(ascii: "+") || b[k] == UInt8(ascii: "-") { k += 1 }
        let integerStart = k
        var digits = false
        while isDigit(k) { k += 1; digits = true }
        let integerEnd = k
        if k < b.count, b[k] == UInt8(ascii: ".") {
            k += 1
            while isDigit(k) { k += 1; digits = true }
        }
        guard digits else { return nil }
        let significandEnd = k
        if k < b.count, b[k] == UInt8(ascii: "e") || b[k] == UInt8(ascii: "E") {
            var e = k + 1
            if e < b.count, b[e] == UInt8(ascii: "+") || b[e] == UInt8(ascii: "-") { e += 1 }
            if isDigit(e) {
                while isDigit(e) { e += 1 }
                k = e
            }
        }
        i = k
        if k == significandEnd, k - integerStart <= 15 {
            var significand: UInt64 = 0
            var scale: UInt64 = 1
            for index in integerStart..<k where index != integerEnd {
                significand = significand * 10 + UInt64(b[index] - 0x30)
                if index > integerEnd { scale *= 10 }
            }
            let magnitude = Double(significand) / Double(scale)
            return b[start] == UInt8(ascii: "-") ? -magnitude : magnitude
        }
        guard let v = Double(String(decoding: b[start..<k], as: UTF8.self)), v.isFinite else { return nil }
        return v
    }

    mutating func unit(in units: [(String, Double)]) -> Double {
        for (name, scale) in units where b[i...].starts(with: name.utf8) {
            i += name.utf8.count
            return scale
        }
        return 1
    }

    mutating func flag() -> Bool? {
        skipSeparators()
        guard i < b.count, b[i] == UInt8(ascii: "0") || b[i] == UInt8(ascii: "1") else { return nil }
        defer { i += 1 }
        return b[i] == UInt8(ascii: "1")
    }

    mutating func letter() -> UInt8? {
        skipSeparators()
        guard i < b.count else { return nil }
        let c = b[i] | 0x20
        guard c >= UInt8(ascii: "a"), c <= UInt8(ascii: "z"), c != UInt8(ascii: "e") else { return nil }
        i += 1
        return b[i - 1]
    }

    mutating func rest() -> String {
        skipSpace()
        let s = String(decoding: b[i...], as: UTF8.self)
        i = b.count
        return s
    }
}

enum SVGPaint {
    case none
    case color(UInt32)
    case current
    case url(String, fallback: VectorPaint)
    case context(VectorPaint)
}

struct SVGStyle {
    var fill: SVGPaint = .color(0x0000_00ff)
    var fillOpacity: Float = 1
    var evenOdd = false
    var stroke: SVGPaint = .none
    var strokeOpacity: Float = 1
    var strokeWidth: Float = 1
    var cap: UInt8 = 0
    var join: UInt8 = 0
    var miter: Float = 4
    var strokeFirst = false
    var markerIndex = 2
    var markers = SVGMarkers()
    var dash: [Float] = []
    var dashOffset: Float = 0
    var color: UInt32?
    var visible = true
    var clipEvenOdd = false
    var fontSize: Double = 16
}

struct SVGBuilder {
    var c = VectorContent()
    var warnings: [String] = []
    let limits: VectorLimits
    var ids: [String: XMLElement] = [:]
    struct PaintKey: Hashable {
        let element: ObjectIdentifier
        let width: CGFloat
        let height: CGFloat
        var fontSize: Double = 0
    }

    var gradientIndex: [PaintKey: Int32] = [:]
    var clipIndex: [PaintKey: Int32] = [:]
    var outerClips: [Int32: [Int32]] = [:]
    var innerClips: [(reference: String, transform: CGAffineTransform)] = []
    var expanding: Set<ObjectIdentifier> = []
    var useDepth = 0
    var markerContext: VectorNode?
    var boxClipDepth = 0
    var viewport = CGSize(width: 300, height: 150)
    var fontSize: Double = 16
    var budget: Int
    let visitLimit: Int
    var visitBudget: Int

    init(limits: VectorLimits) {
        self.limits = limits
        self.budget = limits.maxNodes
        let capped = min(max(limits.maxNodes, 0), Int.max / 4 - 16)
        self.visitLimit = capped * 4 + 64
        self.visitBudget = self.visitLimit
    }

    mutating func warn(_ m: String) {
        if !warnings.contains(m), warnings.count < 32 { warnings.append(m) }
    }

    mutating func collectIds(_ e: XMLElement) {
        if let id = e.attrs["id"], ids[id] == nil { ids[id] = e }
        for c in e.children { collectIds(c) }
    }

    mutating func applyStyleSheets(_ root: XMLElement) throws {
        var sheet = SVGStyleSheet(maximumSteps: limits.maxNodes * 64)
        func read(_ e: XMLElement) {
            if e.name == "style" { sheet.add(e) }
            for child in e.children { read(child) }
        }
        read(root)
        for message in sheet.warnings { warn(message) }
        try sheet.apply(to: root)
    }

    mutating func build(_ root: XMLElement) throws {
        collectIds(root)
        try applyStyleSheets(root)
        if let raw = props(root)["font-size"], let size = SVGBuilder.resolveFontSize(raw, parent: fontSize) {
            fontSize = size
        }
        let box = SVGBuilder.numbers(root.attrs["viewBox"] ?? "")
        let w = rootLength(root, "width")
        let h = rootLength(root, "height")
        var vb: [Double]
        if box.count == 4, box[2] > 0, box[3] > 0 {
            vb = box
        } else {
            if root.attrs["viewBox"] != nil { warn("viewBox ignored: it needs four numbers with a positive size") }
            vb = [0, 0, w ?? 300, h ?? 150]
        }
        var width = w ?? (h.map { $0 * vb[2] / vb[3] } ?? vb[2])
        var height = h ?? (w.map { $0 * vb[3] / vb[2] } ?? vb[3])
        if width <= 0 || height <= 0 { width = vb[2]; height = vb[3] }
        c.viewBox = vb.map { Float($0) }
        c.width = Float(min(width, 100_000))
        c.height = Float(min(height, 100_000))
        (c.align, c.slice) = SVGBuilder.aspect(root.attrs["preserveAspectRatio"])
        viewport = CGSize(width: vb[2], height: vb[3])
        try element(root, isRoot: true, style: SVGStyle(), pending: .identity)
    }

    mutating func rootLength(_ root: XMLElement, _ name: String) -> Double? {
        let styled = props(root)[name].flatMap { SVGBuilder.absoluteLength($0, fontSize: fontSize) }
        return styled ?? root.attrs[name].flatMap { SVGBuilder.absoluteLength($0, fontSize: fontSize) }
    }

    mutating func scanUnsafe(_ attrs: [String: String]) {
        for k in attrs.keys where k.lowercased().hasPrefix("on") { warn("event attributes are ignored") }
    }

    mutating func props(_ e: XMLElement) -> [String: String] {
        guard let style = e.attrs["style"], !style.isEmpty else { return e.attrs }
        var out = e.attrs
        var important: Set<String> = []
        let declarations = SVGStyleSheet.inlineDeclarations(SVGStyleSheet.withoutComments(Array(style.utf8)))
        for decl in declarations {
            guard let colon = decl.firstIndex(of: ":") else { continue }
            let key = decl[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty else { continue }
            let (value, isImportant) = SVGStyleSheet.stripImportant(decl[decl.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines))
            guard !SVGStyleSheet.paints.contains(key) || SVGStyleSheet.isPaint(value) else {
                warn("unknown paint \(value.prefix(32))")
                continue
            }
            for name in SVGStyleSheet.expandedNames(key) {
                if isImportant { important.insert(name) } else if important.contains(name) { continue }
                out[name] = value
            }
        }
        return out
    }

    mutating func inherit(_ parent: SVGStyle, _ p: [String: String]) -> SVGStyle {
        var s = parent
        let savedFontSize = fontSize
        defer { fontSize = savedFontSize }
        if let v = p["font-size"], let size = SVGBuilder.resolveFontSize(v, parent: parent.fontSize) { s.fontSize = size }
        fontSize = s.fontSize
        if let v = p["color"], !SVGBuilder.isInherit(v), let col = SVGBuilder.color(v, current: parent.color) { s.color = col }
        if let v = p["fill"], !SVGBuilder.isInherit(v), let fill = paint(v, current: s.color) { s.fill = fill }
        if let v = p["fill-opacity"], let f = SVGBuilder.fraction(v) { s.fillOpacity = f }
        if let v = p["fill-rule"], !SVGBuilder.isInherit(v) { s.evenOdd = v.trimmingCharacters(in: .whitespaces).lowercased() == "evenodd" }
        if let v = p["clip-rule"], !SVGBuilder.isInherit(v) { s.clipEvenOdd = v.trimmingCharacters(in: .whitespaces).lowercased() == "evenodd" }
        if let v = p["stroke"], !SVGBuilder.isInherit(v), let stroke = paint(v, current: s.color) { s.stroke = stroke }
        if let v = p["stroke-opacity"], let f = SVGBuilder.fraction(v) { s.strokeOpacity = f }
        if let v = p["stroke-width"], let f = length(v, axis: 2), f >= 0 { s.strokeWidth = Float(f) }
        if let v = p["paint-order"], !SVGBuilder.isInherit(v) {
            let order = v.lowercased().split(whereSeparator: \.isWhitespace)
            s.strokeFirst = order.first { $0 == "fill" || $0 == "stroke" } == "stroke"
            s.markerIndex = order.firstIndex(of: "markers") ?? 2
        }
        if let v = p["stroke-linecap"] {
            switch v.trimmingCharacters(in: .whitespaces).lowercased() {
            case "butt": s.cap = 0
            case "round": s.cap = 1
            case "square": s.cap = 2
            default: break
            }
        }
        if let v = p["stroke-linejoin"] {
            switch v.trimmingCharacters(in: .whitespaces).lowercased() {
            case "miter", "miter-clip", "arcs": s.join = 0
            case "round": s.join = 1
            case "bevel": s.join = 2
            default: break
            }
        }
        if let v = p["stroke-miterlimit"], let f = Double(v.trimmingCharacters(in: .whitespaces)), f >= 1, f < 1e4 { s.miter = Float(f) }
        if let v = p["stroke-dasharray"], !SVGBuilder.isInherit(v) {
            if v.trimmingCharacters(in: .whitespaces).lowercased() == "none" {
                s.dash = []
            } else {
                var parsed: [Float] = []
                var valid = !SVGBuilder.hasEmptyCommaComponent(v)
                var hasNonZero = false
                for token in v.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
                    guard let len = length(String(token), axis: 2), len >= 0 else {
                        valid = false
                        break
                    }
                    if len != 0 { hasNonZero = true }
                    parsed.append(Float(len))
                }
                if parsed.isEmpty { valid = false }
                if valid {
                    if !hasNonZero {
                        s.dash = []
                    } else {
                        if parsed.count % 2 == 1 { parsed += parsed }
                        if parsed.count > limits.maxDash {
                            warn("stroke-dasharray longer than \(limits.maxDash) is cut")
                            parsed = Array(parsed.prefix(limits.maxDash - limits.maxDash % 2))
                        }
                        s.dash = parsed
                    }
                }
            }
        }
        if let v = p["stroke-dashoffset"], let f = length(v, axis: 2) { s.dashOffset = Float(f) }
        if let v = p["visibility"], !SVGBuilder.isInherit(v) {
            let trimmed = v.trimmingCharacters(in: .whitespaces).lowercased()
            s.visible = trimmed != "hidden" && trimmed != "collapse"
        }
        if p["filter"].map({ $0.trimmingCharacters(in: .whitespaces).lowercased() != "none" }) == true { warn("filters are not supported and are ignored") }
        if p["mask"].map({ $0.trimmingCharacters(in: .whitespaces).lowercased() != "none" }) == true { warn("masks are not supported and are ignored") }
        if let value = p["marker-start"] ?? p["marker"], !Self.isInherit(value) { s.markers.start = reference(value, kind: "marker") }
        if let value = p["marker-mid"] ?? p["marker"], !Self.isInherit(value) { s.markers.mid = reference(value, kind: "marker") }
        if let value = p["marker-end"] ?? p["marker"], !Self.isInherit(value) { s.markers.end = reference(value, kind: "marker") }
        return s
    }

    mutating func inheritedStyle(_ e: XMLElement) -> SVGStyle {
        let parentStyle = e.parent.map { inheritedStyle($0) } ?? SVGStyle()
        return inherit(parentStyle, props(e))
    }

    mutating func paint(_ raw: String, current: UInt32?) -> SVGPaint? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        let lower = v.lowercased()
        if let context = markerContext, lower == "context-fill" || lower == "context-stroke" {
            let paint = lower == "context-fill" ? context.fill : context.stroke
            if case .gradient = paint {
                warn("gradient context paint on markers is ignored")
                return SVGPaint.none
            }
            return .context(paint)
        }
        if lower == "none" || lower.hasPrefix("context-") { return SVGPaint.none }
        if lower == "currentcolor" { return .current }
        if lower.hasPrefix("url(") {
            guard let close = v.firstIndex(of: ")") else { return SVGPaint.none }
            var ref = v[v.index(v.startIndex, offsetBy: 4)..<close].trimmingCharacters(in: .whitespaces)
            if ref.hasPrefix("\"") || ref.hasPrefix("'") { ref = String(ref.dropFirst().dropLast()) }
            let spare = v[v.index(after: close)...].trimmingCharacters(in: .whitespaces)
            let fallback = spare.lowercased() == "currentcolor" ? VectorPaint.current : SVGBuilder.color(spare, current: current).map { .color($0) } ?? .none
            guard ref.hasPrefix("#") else {
                warn("external references are ignored")
                switch fallback {
                case let .color(color): return .color(color)
                case .current: return .current
                default: return SVGPaint.none
                }
            }
            return .url(String(ref.dropFirst()), fallback: fallback)
        }
        if lower.hasPrefix("var(") {
            warn("CSS variables are not supported")
            return SVGPaint.none
        }
        if let col = SVGBuilder.color(v, current: current) { return .color(col) }
        warn("unknown paint \(v.prefix(32))")
        return nil
    }

    func length(_ raw: String, axis: Int) -> Double? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if v.hasSuffix("%") {
            guard let n = Double(v.dropLast()), n.isFinite else { return nil }
            let base: Double
            switch axis {
            case 0: base = Double(viewport.width)
            case 1: base = Double(viewport.height)
            default: base = (Double(viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot()
            }
            return n / 100 * base
        }
        return SVGBuilder.absoluteLength(v, fontSize: fontSize)
    }

    private static let lengthUnits: [(String, Double)] = [
        ("px", 1), ("pt", 4.0 / 3), ("pc", 16), ("q", 96 / 101.6), ("mm", 96 / 25.4), ("cm", 96 / 2.54), ("in", 96), ("rem", 16), ("em", 16), ("ex", 8),
    ]

    static func absoluteLength(_ raw: String, fontSize: Double = 16) -> Double? {
        let v = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if v.hasSuffix("%") { return nil }
        for (u, k) in lengthUnits where v.hasSuffix(u) {
            guard let n = Double(v.dropLast(u.count).trimmingCharacters(in: .whitespaces)), n.isFinite else { return nil }
            if u == "em" { return n * fontSize }
            if u == "ex" { return n * fontSize * 0.5 }
            return n * k
        }
        guard let n = Double(v), n.isFinite else { return nil }
        return n
    }

    static func resolveFontSize(_ raw: String, parent: Double) -> Double? {
        let v = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if v == "inherit" { return parent }
        if v.hasSuffix("%") {
            guard let n = Double(v.dropLast().trimmingCharacters(in: .whitespaces)), n.isFinite, n >= 0 else { return nil }
            return n / 100 * parent
        }
        guard let size = absoluteLength(v, fontSize: parent), size >= 0 else { return nil }
        return size
    }

    static func isInherit(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespaces).lowercased() == "inherit"
    }

    static func hasEmptyCommaComponent(_ raw: String) -> Bool {
        var sawComma = false
        var hasValue = false
        for character in raw {
            if character == "," {
                guard hasValue else { return true }
                hasValue = false
                sawComma = true
            } else if !(character == " " || character == "\t" || character == "\n" || character == "\r" || character == "\u{000C}") {
                hasValue = true
            }
        }
        return sawComma && !hasValue
    }

    static func fraction(_ raw: String) -> Float? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if v.hasSuffix("%") {
            guard let n = Double(v.dropLast()), n.isFinite else { return nil }
            return Float(max(0, min(1, n / 100)))
        }
        guard let n = Double(v), n.isFinite else { return nil }
        return Float(max(0, min(1, n)))
    }

    static func numbers(_ s: String) -> [Double] {
        var scanner = NumberScanner(s)
        var out: [Double] = []
        while let n = scanner.number() { out.append(n) }
        return out
    }

    static func aspect(_ raw: String?) -> (UInt8, Bool) {
        guard let raw = raw else { return (5, false) }
        var alignPart: String?
        var secondPart: String?
        for bytes in raw.utf8.split(whereSeparator: XMLReader.isSpace) {
            let token = String(decoding: bytes, as: UTF8.self)
            guard token != "defer" else { continue }
            if alignPart == nil {
                alignPart = token
            } else {
                secondPart = token
                break
            }
        }
        guard let a = alignPart else { return (5, false) }
        let slice = secondPart == "slice"
        if a == "none" { return (0, false) }
        guard a.count == 8 else { return (5, slice) }
        let x: Int
        switch a.prefix(4) {
        case "xMin": x = 0
        case "xMid": x = 1
        case "xMax": x = 2
        default: return (5, slice)
        }
        let y: Int
        switch a.suffix(4) {
        case "YMin": y = 0
        case "YMid": y = 1
        case "YMax": y = 2
        default: return (5, slice)
        }
        return (UInt8(1 + x + 3 * y), slice)
    }

    static func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, v.rounded()))) }
        return byte(r) << 24 | byte(g) << 16 | byte(b) << 8 | byte(a * 255)
    }

    private static func hexNibble(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 48...57: return UInt32(byte - 48)
        case 65...70: return UInt32(byte - 55)
        case 97...102: return UInt32(byte - 87)
        default: return nil
        }
    }

    private static func parseHexColor(_ raw: String) -> UInt32? {
        let bytes = raw.utf8
        let digits = bytes.dropFirst()
        let count = digits.count
        guard count == 3 || count == 4 || count == 6 || count == 8 else { return nil }
        var n: UInt32 = 0
        for byte in digits {
            guard let nibble = hexNibble(byte) else { return nil }
            n = (n << 4) | nibble
        }
        switch count {
        case 3: return expand(n, 3) << 8 | 0xff
        case 4: return expand(n, 4)
        case 6: return n << 8 | 0xff
        case 8: return n
        default: return nil
        }
    }

    static func color(_ raw: String, current: UInt32?) -> UInt32? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if v.isEmpty { return nil }
        if v.utf8.first == 35 { return parseHexColor(v) }
        let lower = v.lowercased()
        if lower == "currentcolor" { return current }
        if lower == "transparent" { return 0 }
        if let open = lower.firstIndex(of: "("), lower.hasSuffix(")") {
            let fn = lower[..<open]
            let body = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
            var items: [String] = []
            var item = ""
            func flushItem() {
                guard !item.isEmpty else { return }
                items.append(item)
                item.removeAll(keepingCapacity: true)
            }
            for scalar in body.unicodeScalars {
                switch scalar {
                case ",", "/":
                    flushItem()
                    items.append(String(scalar))
                case " ", "\t", "\n", "\r", "\u{000C}":
                    flushItem()
                default:
                    item.unicodeScalars.append(scalar)
                }
            }
            flushItem()
            func colorValue(_ item: String) -> String? {
                item == "," || item == "/" ? nil : item
            }
            let parts: [String]
            if items.contains(",") {
                guard items.count == 5 || items.count == 7 else { return nil }
                var separated: [String] = []
                for (index, item) in items.enumerated() {
                    if index % 2 == 1 {
                        guard item == "," else { return nil }
                    } else {
                        guard let value = colorValue(item) else { return nil }
                        separated.append(value)
                    }
                }
                parts = separated
            } else if let slash = items.firstIndex(of: "/") {
                guard slash == 3, items.count == 5 else { return nil }
                var separated: [String] = []
                for item in items[..<slash] + items[(slash + 1)...] {
                    guard let value = colorValue(item) else { return nil }
                    separated.append(value)
                }
                parts = separated
            } else {
                guard items.count == 3 else { return nil }
                parts = items
            }
            let legacyColor = body.contains(",")
            func channel(_ s: String, _ scale: Double) -> Double? {
                if !legacyColor && s == "none" { return 0 }
                if s.hasSuffix("%") {
                    guard let value = Double(s.dropLast()), value.isFinite else { return nil }
                    return value / 100 * scale
                }
                guard let value = Double(s), value.isFinite else { return nil }
                return value
            }
            let alpha: Double
            if parts.count == 4 {
                guard let parsed = channel(parts[3], 1) else { return nil }
                alpha = parsed
            } else {
                alpha = 1
            }
            func hslComponent(_ s: String) -> Double? {
                if !legacyColor && s == "none" { return 0 }
                if legacyColor, !s.hasSuffix("%") { return nil }
                let digits = s.hasSuffix("%") ? String(s.dropLast()) : s
                guard let value = Double(digits), value.isFinite else { return nil }
                return value / 100
            }
            func hue(_ s: String) -> Double? {
                if !legacyColor && s == "none" { return 0 }
                for (unit, period) in [("deg", 360.0), ("grad", 400.0), ("rad", 2 * Double.pi), ("turn", 1.0)] where s.hasSuffix(unit) {
                    guard let value = Double(s.dropLast(unit.count)), value.isFinite else { return nil }
                    return value.truncatingRemainder(dividingBy: period) * (360 / period)
                }
                guard let value = Double(s), value.isFinite else { return nil }
                return value
            }
            switch fn {
            case "rgb", "rgba":
                if legacyColor {
                    let percentages = parts[..<3].map { $0.hasSuffix("%") }
                    guard percentages.allSatisfy({ $0 }) || percentages.allSatisfy({ !$0 }) else { return nil }
                }
                guard let r = channel(parts[0], 255), let g = channel(parts[1], 255), let b = channel(parts[2], 255) else { return nil }
                return rgba(r, g, b, max(0, min(1, alpha)))
            case "hsl", "hsla":
                guard let h = hue(parts[0]), let s = hslComponent(parts[1]), let l = hslComponent(parts[2]) else { return nil }
                let (r, g, b) = hsl(h, s, l)
                return rgba(r * 255, g * 255, b * 255, max(0, min(1, alpha)))
            default: return nil
            }
        }
        return namedColors[lower].map { $0 << 8 | 0xff }
    }

    static func expand(_ n: UInt32, _ digits: Int) -> UInt32 {
        var out: UInt32 = 0
        for k in (0..<digits).reversed() {
            let d = (n >> (UInt32(k) * 4)) & 0xf
            out = out << 8 | (d << 4 | d)
        }
        return out
    }

    static func hsl(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let s = max(0, s)
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func f(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return (f(hh + 1.0 / 3), f(hh), f(hh - 1.0 / 3))
    }

    static let namedColors: [String: UInt32] = {
        let table = "aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22 fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080 grey 808080 green 008000 greenyellow adff2f honeydew f0fff0 hotpink ff69b4 indianred cd5c5c indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00 lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3 lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1 lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32 linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3 mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585 midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080 oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6 palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9 peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399 red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460 seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3 white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32"
        var out: [String: UInt32] = [:]
        let words = table.split(separator: " ")
        var k = 0
        while k + 1 < words.count {
            out[String(words[k])] = UInt32(words[k + 1], radix: 16)
            k += 2
        }
        return out
    }()

    private static let transformUnits: [(String, Double)] = lengthUnits + [("deg", 1), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)]

    static func transform(_ raw: String?) -> CGAffineTransform {
        guard let raw = raw, !raw.isEmpty else { return .identity }
        var scanner = NumberScanner(raw)
        var result = CGAffineTransform.identity

        func consume(_ byte: UInt8) -> Bool {
            guard scanner.i < scanner.b.count, scanner.b[scanner.i] == byte else { return false }
            scanner.i += 1
            return true
        }

        func transformName() -> String? {
            let start = scanner.i
            while scanner.i < scanner.b.count {
                let byte = scanner.b[scanner.i]
                guard (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) else { break }
                scanner.i += 1
            }
            guard scanner.i > start else { return nil }
            return String(decoding: scanner.b[start..<scanner.i], as: UTF8.self)
        }

        func arguments() -> [CGFloat]? {
            var values: [CGFloat] = []
            scanner.skipSpace()
            if consume(UInt8(ascii: ")")) { return values }
            while true {
                guard let value = scanner.numberHere() else { return nil }
                values.append(CGFloat(value * scanner.unit(in: transformUnits)))
                scanner.skipSpace()
                if consume(UInt8(ascii: ")")) { return values }
                if consume(UInt8(ascii: ",")) { scanner.skipSpace() }
            }
        }

        scanner.skipSpace()
        while !scanner.atEnd {
            guard let name = transformName() else { return .identity }
            scanner.skipSpace()
            guard consume(UInt8(ascii: "(")), let arguments = arguments() else { return .identity }

            var t = CGAffineTransform.identity
            switch name {
            case "matrix" where arguments.count == 6:
                t = CGAffineTransform(a: arguments[0], b: arguments[1], c: arguments[2], d: arguments[3], tx: arguments[4], ty: arguments[5])
            case "translate" where arguments.count == 1 || arguments.count == 2:
                t = CGAffineTransform(translationX: arguments[0], y: arguments.count > 1 ? arguments[1] : 0)
            case "scale" where arguments.count == 1 || arguments.count == 2:
                t = CGAffineTransform(scaleX: arguments[0], y: arguments.count > 1 ? arguments[1] : arguments[0])
            case "translateX" where arguments.count == 1:
                t = CGAffineTransform(translationX: arguments[0], y: 0)
            case "translateY" where arguments.count == 1:
                t = CGAffineTransform(translationX: 0, y: arguments[0])
            case "scaleX" where arguments.count == 1:
                t = CGAffineTransform(scaleX: arguments[0], y: 1)
            case "scaleY" where arguments.count == 1:
                t = CGAffineTransform(scaleX: 1, y: arguments[0])
            case "rotate" where arguments.count == 1 || arguments.count == 3:
                let angle = arguments[0] * .pi / 180
                if arguments.count == 3 {
                    t = CGAffineTransform(translationX: -arguments[1], y: -arguments[2]).concatenating(CGAffineTransform(rotationAngle: angle)).concatenating(CGAffineTransform(translationX: arguments[1], y: arguments[2]))
                } else {
                    t = CGAffineTransform(rotationAngle: angle)
                }
            case "skewX" where arguments.count == 1:
                t = CGAffineTransform(a: 1, b: 0, c: tan(arguments[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY" where arguments.count == 1:
                t = CGAffineTransform(a: 1, b: tan(arguments[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default:
                return .identity
            }
            result = t.concatenating(result)

            scanner.skipSpace()
            if consume(UInt8(ascii: ",")) {
                scanner.skipSpace()
                guard !scanner.atEnd else { return .identity }
            }
        }
        return result
    }

    mutating func transform(_ p: [String: String]) -> CGAffineTransform {
        let t = SVGBuilder.transform(p["transform"])
        guard !t.isIdentity, let raw = p["transform-origin"], let origin = transformOrigin(raw) else { return t }
        if let box = p["transform-box"]?.trimmingCharacters(in: .whitespaces).lowercased(), box != "view-box" {
            warn("transform-origin is ignored with transform-box \(box.prefix(32))")
            return t
        }
        return CGAffineTransform(translationX: -origin.x, y: -origin.y).concatenating(t).concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
    }

    func transformOrigin(_ raw: String) -> CGPoint? {
        var parts = raw.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        if parts.count == 1 { parts.append("center") }
        if ["top", "bottom"].contains(parts[0]) || ["left", "right"].contains(parts[1]) { parts.swapAt(0, 1) }
        func position(_ part: String, _ axis: Int, _ low: String, _ high: String) -> Double? {
            length([low: "0%", "center": "50%", high: "100%"][part] ?? part, axis: axis)
        }
        guard let x = position(parts[0], 0, "left", "right"), let y = position(parts[1], 1, "top", "bottom") else { return nil }
        return CGPoint(x: x, y: y)
    }

    mutating func addTransform(_ t: CGAffineTransform) -> Int32 {
        guard !t.isIdentity else { return -1 }
        let values = [t.a, t.b, t.c, t.d, t.tx, t.ty].map { Float($0) }
        guard values.allSatisfy({ $0.isFinite && abs($0) < 1e7 }) else { return -1 }
        c.transforms += values
        return Int32(c.transforms.count / 6 - 1)
    }

    mutating func spend() throws {
        budget -= 1
        guard budget >= 0 else { throw SVGError(message: "more than \(limits.maxNodes) drawn elements") }
    }

    mutating func spendVisit() throws {
        visitBudget -= 1
        guard visitBudget >= 0 else { throw SVGError(message: "more than \(visitLimit) expanded elements") }
    }

    static let ignoredSilently: Set<String> = ["title", "desc", "metadata", "defs", "linearGradient", "radialGradient", "clipPath", "marker", "symbol", "stop", "style"]
    static let unsupported: [String: String] = [
        "script": "scripts are never run and are ignored",
        "foreignObject": "foreignObject is not supported and is ignored",
        "image": "images are not supported and are ignored",
        "filter": "filters are not supported and are ignored",
        "mask": "masks are not supported and are ignored",
        "pattern": "patterns are not supported and are ignored",
        "text": "text is not supported; convert it to paths",
        "animate": "SVG animations are ignored; animate with Loom modifiers",
        "animateTransform": "SVG animations are ignored; animate with Loom modifiers",
        "animateMotion": "SVG animations are ignored; animate with Loom modifiers",
        "set": "SVG animations are ignored; animate with Loom modifiers",
        "iframe": "iframe is not supported and is ignored",
        "video": "video is not supported and is ignored",
        "audio": "audio is not supported and is ignored",
    ]

    static let drawable: Set<String> = ["g", "svg", "a", "switch", "use", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon"]

    static func switchChoice(_ e: XMLElement) -> [XMLElement] {
        let eligible = e.children.filter { $0.attrs["requiredExtensions"] == nil && !ignoredSilently.contains($0.name) }
        return (eligible.first { drawable.contains($0.name) } ?? eligible.first).map { [$0] } ?? []
    }

    mutating func element(_ e: XMLElement, isRoot: Bool = false, style parentStyle: SVGStyle, pending: CGAffineTransform, extra: CGAffineTransform = .identity) throws {
        try spendVisit()
        if SVGBuilder.ignoredSilently.contains(e.name) { return }
        if let message = SVGBuilder.unsupported[e.name] { warn(message); return }
        var p = props(e)
        scanUnsafe(e.attrs)
        if p["display"]?.trimmingCharacters(in: .whitespaces).lowercased() == "none" { return }
        let parentFontSize = fontSize
        defer { fontSize = parentFontSize }
        let style = inherit(parentStyle, p)
        fontSize = style.fontSize
        var local = transform(p).concatenating(extra), pending = pending
        let opacity = SVGBuilder.fraction(p["opacity"] ?? "1") ?? 1
        let clip = try clipReference(p["clip-path"]), outer = outerClips[clip] ?? []
        let clipsToBox = (outer + [clip]).contains { $0 >= 0 && !c.clips[Int($0)].userSpace }
        if clipsToBox { boxClipDepth += 1 }
        defer { if clipsToBox { boxClipDepth -= 1 } }
        let parentViewport = viewport
        defer { viewport = parentViewport }
        if e.name == "svg", !isRoot {
            guard let fit = nestedViewport(e, p) else { return }
            local = fit.concatenating(local)
        } else if e.name == "use", !outer.isEmpty {
            local = usePlacement(p).concatenating(local)
            (p["x"], p["y"]) = (nil, nil)
        }
        var groups: [Int] = []
        defer { groups.reversed().forEach { closeGroup($0) } }
        for clip in outer {
            try spend()
            var n = VectorNode()
            n.group = true
            n.transform = addTransform(local.concatenating(pending))
            n.clip = clip
            groups.append(c.nodes.count)
            c.nodes.append(n)
            (local, pending) = (.identity, .identity)
        }
        switch e.name {
        case "g", "svg", "a", "switch":
            if e.name == "a" { warn("links are not followed; <a> draws as a group") }
            let children = e.name == "switch" ? SVGBuilder.switchChoice(e) : e.children
            if opacity < 1 || clip >= 0 {
                try spend()
                let index = c.nodes.count
                var n = VectorNode()
                n.group = true
                n.transform = addTransform(local.concatenating(pending))
                n.opacity = opacity
                n.clip = clip
                c.nodes.append(n)
                for child in children { try element(child, style: style, pending: .identity) }
                closeGroup(index)
            } else {
                let t = local.concatenating(pending)
                for child in children { try element(child, style: style, pending: t) }
            }
        case "use":
            try use(e, p, style: style, local: local, pending: pending, opacity: opacity, clip: clip)
        case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon":
            guard style.visible || boxClipDepth > 0 else { return }
            let fill = style.visible ? try resolve(style.fill, current: style.color) : .none
            let hasMarkers = style.visible && !style.markers.isEmpty
            let marked = hasMarkers && boxClipDepth == 0
            if hasMarkers && !marked { warn("markers under an objectBoundingBox clip are ignored") }
            let stroke = style.visible && (style.strokeWidth > 0 || marked) ? try resolve(style.stroke, current: style.color) : .none
            guard !fill.isNone || !stroke.isNone || marked || boxClipDepth > 0 else { return }
            let verbStart = c.verbs.count, pointStart = c.points.count
            let joins = shape(e, p, marked: marked)
            let verbCount = c.verbs.count - verbStart
            guard verbCount > 0 else { return }
            var n = VectorNode()
            n.transform = addTransform(local.concatenating(pending))
            n.opacity = opacity
            n.clip = clip
            n.verbStart = Int32(verbStart)
            n.verbCount = Int32(verbCount)
            n.pointStart = Int32(pointStart)
            n.fill = fill
            n.fillOpacity = style.fillOpacity
            n.evenOdd = style.evenOdd
            n.stroke = stroke
            n.strokeOpacity = style.strokeOpacity
            n.strokeWidth = style.strokeWidth
            n.cap = style.cap
            n.join = style.join
            n.miter = style.miter
            if !style.dash.isEmpty, !n.stroke.isNone {
                n.dashStart = Int32(c.dashes.count)
                n.dashCount = Int32(style.dash.count)
                let scale = dashScale(e, n, style)
                c.dashes += style.dash.map { $0 * scale }
                n.dashOffset = style.dashOffset * scale
            }
            if marked || (style.strokeFirst && !fill.isNone && !stroke.isNone) {
                try appendLayers(n, style: style, marked: marked, skipping: joins)
            } else {
                try appendShape(n)
            }
        default:
            if !e.name.contains(":") { warn("<\(e.name)> is not supported and is ignored") }
        }
    }

    mutating func closeGroup(_ index: Int) {
        c.nodes[index].end = Int32(c.nodes.count)
        if c.nodes.count == index + 1 { c.nodes.removeLast() }
    }

    mutating func appendShape(_ shape: VectorNode) throws {
        try spend()
        var node = shape
        if node.stroke.isNone {
            (node.strokeOpacity, node.strokeWidth, node.cap, node.join, node.miter) = (1, 1, 0, 0, 4)
            (node.dashStart, node.dashCount, node.dashOffset) = (0, 0, 0)
        }
        node.end = Int32(c.nodes.count + 1)
        c.nodes.append(node)
    }

    func dashScale(_ e: XMLElement, _ n: VectorNode, _ style: SVGStyle) -> Float {
        guard let authored = e.attrs["pathLength"].flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), authored > 0 else { return 1 }
        let scale = Float(c.outlineLength(n) / authored)
        let longest = (style.dash + [abs(style.dashOffset)]).max() ?? 0
        return scale > 0 && longest * scale < 1e7 ? scale : 1
    }

    mutating func nestedViewport(_ e: XMLElement, _ p: [String: String]) -> CGAffineTransform? {
        let x = p["x"].flatMap { length($0, axis: 0) } ?? 0
        let y = p["y"].flatMap { length($0, axis: 1) } ?? 0
        let box = SVGBuilder.numbers(e.attrs["viewBox"] ?? "")
        let vw = p["width"].flatMap { length($0, axis: 0) } ?? Double(viewport.width)
        let vh = p["height"].flatMap { length($0, axis: 1) } ?? Double(viewport.height)
        guard vw != 0, vh != 0 else { return nil }
        viewport = CGSize(width: vw, height: vh)
        var t = CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y))
        if box.count == 4, box[2] > 0, box[3] > 0, vw > 0, vh > 0 {
            let (align, slice) = SVGBuilder.aspect(e.attrs["preserveAspectRatio"])
            let fit = SVGBuilder.fit(viewBox: CGRect(x: box[0], y: box[1], width: box[2], height: box[3]), into: CGSize(width: vw, height: vh), align: align, slice: slice)
            t = fit.concatenating(t)
            viewport = CGSize(width: box[2], height: box[3])
        }
        return t
    }

    public static func fit(viewBox v: CGRect, into size: CGSize, align: UInt8, slice: Bool) -> CGAffineTransform {
        var sx = size.width / v.width, sy = size.height / v.height
        var tx: CGFloat = 0, ty: CGFloat = 0
        if align != 0 {
            let k = slice ? max(sx, sy) : min(sx, sy)
            sx = k
            sy = k
            let ax = CGFloat((Int(align) - 1) % 3) / 2, ay = CGFloat((Int(align) - 1) / 3) / 2
            tx = (size.width - v.width * k) * ax
            ty = (size.height - v.height * k) * ay
        }
        return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: tx - v.minX * sx, ty: ty - v.minY * sy)
    }

    mutating func use(_ e: XMLElement, _ p: [String: String], style: SVGStyle, local: CGAffineTransform, pending: CGAffineTransform, opacity: Float, clip: Int32) throws {
        guard let href = e.attrs["href"] ?? e.attrs["xlink:href"] else { return }
        guard href.hasPrefix("#") else { warn("external references are ignored"); return }
        guard let target = ids[String(href.dropFirst())] else { return }
        let id = ObjectIdentifier(target)
        guard !expanding.contains(id) else { warn("a <use> cycle is ignored"); return }
        guard useDepth < limits.maxUseDepth else { throw SVGError(message: "<use> nested deeper than \(limits.maxUseDepth)") }
        expanding.insert(id)
        useDepth += 1
        defer { expanding.remove(id); useDepth -= 1 }
        let placement = usePlacement(p).concatenating(local)
        var content = CGAffineTransform.identity
        let g = XMLElement(name: "g", attrs: [:])
        let outer = viewport
        defer { viewport = outer }
        if target.name == "symbol" || target.name == "svg" {
            var geometry = props(target).filter {
                $0.key == "width" || $0.key == "height" || (target.name == "svg" && ($0.key == "x" || $0.key == "y"))
            }
            geometry.merge(p.filter { $0.key == "width" || $0.key == "height" }) { $1 }
            guard let fit = nestedViewport(target, geometry) else { return }
            content = fit
            g.children = target.children
            var attrs = target.attrs
            attrs["transform"] = nil
            attrs["viewBox"] = nil
            if target.name == "symbol" { attrs["style", default: ""] += ";display:inline !important" }
            g.attrs = attrs
        } else {
            g.children = [target]
        }
        var shown = g
        if opacity < 1 {
            if props(g)["opacity"] != nil {
                shown = XMLElement(name: "g", attrs: [:])
                shown.children = [g]
            }
            shown.attrs["opacity"] = String(opacity)
        }
        if clip >= 0 {
            try spend()
            let index = c.nodes.count
            var n = VectorNode()
            n.group = true
            n.transform = addTransform(placement.concatenating(pending))
            n.clip = clip
            c.nodes.append(n)
            try element(shown, style: style, pending: .identity, extra: content)
            c.nodes[index].end = Int32(c.nodes.count)
        } else {
            try element(shown, style: style, pending: pending, extra: content.concatenating(placement))
        }
    }

    func usePlacement(_ p: [String: String]) -> CGAffineTransform {
        CGAffineTransform(translationX: CGFloat(p["x"].flatMap { length($0, axis: 0) } ?? 0), y: CGFloat(p["y"].flatMap { length($0, axis: 1) } ?? 0))
    }

    mutating func resolve(_ paint: SVGPaint, current: UInt32?) throws -> VectorPaint {
        switch paint {
        case .none: return .none
        case let .color(col): return .color(col)
        case .current: return current.map { .color($0) } ?? .current
        case let .context(value): return value
        case let .url(id, fallback):
            if let target = ids[id] {
                if target.name == "linearGradient" || target.name == "radialGradient" { return try gradient(target) }
                if target.name == "pattern" { warn("patterns are not supported and are ignored") }
            }
            return fallback == .current ? try resolve(.current, current: current) : fallback
        }
    }

    func chain(_ e: XMLElement) -> [XMLElement] {
        var out = [e]
        var cur = e
        while out.count < 8, let href = cur.attrs["href"] ?? cur.attrs["xlink:href"], href.hasPrefix("#"), let next = ids[String(href.dropFirst())], !out.contains(where: { $0 === next }), next.name.hasSuffix("Gradient") {
            out.append(next)
            cur = next
        }
        return out
    }

    func paintKey(_ e: XMLElement, userSpace: Bool) -> PaintKey {
        let size = userSpace ? viewport : .zero
        return PaintKey(element: ObjectIdentifier(e), width: size.width, height: size.height, fontSize: userSpace ? fontSize : 0)
    }

    mutating func gradient(_ e: XMLElement) throws -> VectorPaint {
        let links = chain(e)
        func attr(_ name: String) -> String? {
            for l in links { if let v = l.attrs[name] { return v } }
            return nil
        }
        var g = VectorGradient()
        g.radial = e.name == "radialGradient"
        g.userSpace = attr("gradientUnits") == "userSpaceOnUse"
        let key = paintKey(e, userSpace: g.userSpace)
        if let i = gradientIndex[key] { return i >= 0 ? .gradient(i) : .none }
        switch attr("spreadMethod") {
        case "reflect": g.spread = 1
        case "repeat": g.spread = 2
        default: g.spread = 0
        }
        let gt = SVGBuilder.transform(attr("gradientTransform"))
        func coord(_ name: String, _ fallback: Double, axis: Int) -> Float {
            guard let v = attr(name) else { return Float(fallback) }
            if g.userSpace { return Float(length(v, axis: axis) ?? fallback) }
            let t = v.trimmingCharacters(in: .whitespaces)
            if t.hasSuffix("%") { return Float((Double(t.dropLast()) ?? fallback * 100) / 100) }
            return Float(Double(t) ?? fallback)
        }
        let w = Double(viewport.width), h = Double(viewport.height), d = (w * w + h * h).squareRoot() / 2.squareRoot()
        if g.radial {
            let cx = coord("cx", g.userSpace ? w / 2 : 0.5, axis: 0), cy = coord("cy", g.userSpace ? h / 2 : 0.5, axis: 1)
            let r = coord("r", g.userSpace ? d / 2 : 0.5, axis: 2)
            g.coords = [cx, cy, r, coord("fx", Double(cx), axis: 0), coord("fy", Double(cy), axis: 1), coord("fr", 0, axis: 2)]
        } else {
            g.coords = [coord("x1", 0, axis: 0), coord("y1", 0, axis: 1), coord("x2", g.userSpace ? w : 1, axis: 0), coord("y2", 0, axis: 1)]
        }
        let stopsOwner = links.first { l in l.children.contains { $0.name == "stop" } }
        var last: Float = 0
        for s in stopsOwner?.children ?? [] where s.name == "stop" {
            let sp = props(s)
            var offset = Float(0)
            if let o = sp["offset"]?.trimmingCharacters(in: .whitespaces) {
                if o.hasSuffix("%") { offset = Float((Double(o.dropLast()) ?? 0) / 100) } else { offset = Float(Double(o) ?? 0) }
            }
            offset = max(last, min(1, max(0, offset)))
            last = offset
            var col = SVGBuilder.color(sp["stop-color"] ?? "black", current: nil) ?? 0x0000_00ff
            if (sp["stop-color"] ?? "").lowercased() == "currentcolor" { warn("currentColor in gradient stops draws black") }
            let alpha = Float(col & 0xff) / 255 * (SVGBuilder.fraction(sp["stop-opacity"] ?? "1") ?? 1)
            col = col & 0xffff_ff00 | UInt32(max(0, min(255, (alpha * 255).rounded())))
            g.offsets.append(offset)
            g.colors.append(col)
            guard g.offsets.count <= limits.maxStops else { throw SVGError(message: "a gradient has more than \(limits.maxStops) stops") }
        }
        let result: VectorPaint
        if g.offsets.isEmpty {
            result = .none
            gradientIndex[key] = -1
        } else if g.offsets.count == 1 || (g.radial ? g.coords[2] == 0 : g.coords[0] == g.coords[2] && g.coords[1] == g.coords[3]) {
            result = .color(g.colors[g.colors.count - 1])
        } else {
            guard c.gradients.count < limits.maxGradients else { throw SVGError(message: "more than \(limits.maxGradients) gradients") }
            g.transform = addTransform(gt)
            c.gradients.append(g)
            let index = Int32(c.gradients.count - 1)
            gradientIndex[key] = index
            result = .gradient(index)
        }
        return result
    }

    mutating func reference(_ raw: String?, kind: String) -> XMLElement? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), raw.lowercased().hasPrefix("url(") else { return nil }
        guard let close = raw.firstIndex(of: ")") else { return nil }
        var ref = raw[raw.index(raw.startIndex, offsetBy: 4)..<close].trimmingCharacters(in: .whitespaces)
        if ref.hasPrefix("\"") || ref.hasPrefix("'") { ref = String(ref.dropFirst().dropLast()) }
        guard ref.hasPrefix("#") else { warn("external references are ignored"); return nil }
        guard let target = ids[String(ref.dropFirst())], target.name == kind else {
            if kind == "marker" { warn("missing marker reference") }
            return nil
        }
        return target
    }

    mutating func clipReference(_ raw: String?) throws -> Int32 {
        guard let target = reference(raw, kind: "clipPath") else { return -1 }
        let userSpace = target.attrs["clipPathUnits"] != "objectBoundingBox"
        let key = paintKey(target, userSpace: userSpace), id = ObjectIdentifier(target)
        if let i = clipIndex[key] { return i }
        guard !expanding.contains(id) else { warn("a clip-path cycle is ignored"); return -1 }
        expanding.insert(id)
        let siblings = innerClips
        innerClips = []
        defer { expanding.remove(id); innerClips = siblings }
        let own = transform(target.attrs)
        var around = try clips(props(target)["clip-path"], moved: own)
        var k = VectorClip()
        k.userSpace = userSpace
        k.transform = addTransform(own)
        k.start = Int32(c.clipNodes.count)
        let base = inheritedStyle(target)
        let outer = viewport
        defer { viewport = outer }
        if !userSpace { viewport = CGSize(width: 1, height: 1) }
        try clipShapes(target.children, style: base, pending: .identity, depth: 0)
        k.end = Int32(c.clipNodes.count)
        if k.end - k.start == 1 {
            for inner in innerClips { around += try clips(inner.reference, moved: inner.transform.concatenating(own), userSpace: userSpace) }
        } else if !innerClips.isEmpty {
            warn("clip-path on one of several shapes in a clipPath is ignored")
        }
        let index = try addClip(k)
        clipIndex[key] = index
        outerClips[index] = around
        return index
    }

    mutating func addClip(_ clip: VectorClip) throws -> Int32 {
        guard c.clips.count < limits.maxClips else { throw SVGError(message: "more than \(limits.maxClips) clip paths") }
        c.clips.append(clip)
        return Int32(c.clips.count - 1)
    }

    mutating func clips(_ reference: String?, moved transform: CGAffineTransform, userSpace: Bool = true) throws -> [Int32] {
        let index = try clipReference(reference)
        guard index >= 0 else { return [] }
        return try ((outerClips[index] ?? []) + [index]).map { index in
            var clip = c.clips[Int(index)]
            guard clip.userSpace, !transform.isIdentity || !userSpace else { return index }
            clip.userSpace = userSpace
            clip.transform = addTransform(c.transform(clip.transform).concatenating(transform))
            return try addClip(clip)
        }
    }

    mutating func clipShapes(_ list: [XMLElement], style: SVGStyle, pending: CGAffineTransform, depth: Int) throws {
        guard depth < 8 else { return }
        let savedFontSize = fontSize
        defer { fontSize = savedFontSize }
        for e in list {
            try spendVisit()
            let p = props(e)
            if p["display"]?.trimmingCharacters(in: .whitespaces).lowercased() == "none" { continue }
            let s = inherit(style, p)
            fontSize = s.fontSize
            let t = transform(p).concatenating(pending)
            switch e.name {
            case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon":
                guard s.visible else { continue }
                let verbStart = c.verbs.count, pointStart = c.points.count
                shape(e, p)
                guard c.verbs.count > verbStart else { continue }
                try spend()
                var n = VectorNode()
                n.end = Int32(c.clipNodes.count + 1)
                n.transform = addTransform(t)
                n.verbStart = Int32(verbStart)
                n.verbCount = Int32(c.verbs.count - verbStart)
                n.pointStart = Int32(pointStart)
                n.evenOdd = s.clipEvenOdd
                n.stroke = .none
                c.clipNodes.append(n)
                if let reference = p["clip-path"], reference.lowercased().contains("url(") { innerClips.append((reference, t)) }
            case "use":
                guard let href = e.attrs["href"] ?? e.attrs["xlink:href"], href.hasPrefix("#"), let target = ids[String(href.dropFirst())] else { continue }
                let id = ObjectIdentifier(target)
                guard !expanding.contains(id) else { warn("a <use> cycle is ignored"); continue }
                guard useDepth < limits.maxUseDepth else { throw SVGError(message: "<use> nested deeper than \(limits.maxUseDepth)") }
                expanding.insert(id)
                useDepth += 1
                defer { expanding.remove(id); useDepth -= 1 }
                let placed = usePlacement(p).concatenating(t)
                if let reference = p["clip-path"], reference.lowercased().contains("url(") { innerClips.append((reference, placed)) }
                try clipShapes([target], style: s, pending: placed, depth: depth + 1)
            case "g":
                try clipShapes(e.children, style: s, pending: t, depth: depth + 1)
            case "text":
                warn("text is not supported; convert it to paths")
            default:
                continue
            }
        }
    }

    @discardableResult
    mutating func shape(_ e: XMLElement, _ p: [String: String], marked: Bool = false) -> Set<Int> {
        func len(_ k: String, _ axis: Int) -> Double? { p[k].flatMap { length($0, axis: axis) } }
        var path = PathSink(points: [], verbs: [], joins: marked ? [] : nil)
        swap(&path.points, &c.points)
        swap(&path.verbs, &c.verbs)
        defer {
            swap(&path.points, &c.points)
            swap(&path.verbs, &c.verbs)
        }
        switch e.name {
        case "path":
            if let d = p["d"] {
                if !path.parse(d, maxPoints: limits.maxPoints * 2 - path.points.count) { warn("path data has an error; drawn up to it") }
            }
        case "rect":
            let x = len("x", 0) ?? 0, y = len("y", 1) ?? 0
            guard let w = len("width", 0), let h = len("height", 1), w > 0, h > 0 else { break }
            let rawRx = len("rx", 0)
            let rawRy = len("ry", 1)
            let validRx = rawRx.flatMap { $0 >= 0 ? $0 : nil }
            let validRy = rawRy.flatMap { $0 >= 0 ? $0 : nil }
            let rx = validRx ?? validRy ?? 0
            let ry = validRy ?? rx
            path.rect(x, y, w, h, min(rx, w / 2), min(ry, h / 2))
        case "circle":
            guard let r = len("r", 2), r > 0 else { break }
            path.ellipse(len("cx", 0) ?? 0, len("cy", 1) ?? 0, r, r)
        case "ellipse":
            var rx = len("rx", 0), ry = len("ry", 1)
            if rx == nil { rx = ry }
            if ry == nil { ry = rx }
            guard let a = rx, let b = ry, a > 0, b > 0 else { break }
            path.ellipse(len("cx", 0) ?? 0, len("cy", 1) ?? 0, a, b)
        case "line":
            path.move(len("x1", 0) ?? 0, len("y1", 1) ?? 0)
            path.line(len("x2", 0) ?? 0, len("y2", 1) ?? 0)
        case "polyline", "polygon":
            let n = SVGBuilder.numbers(p["points"] ?? "")
            var k = 0
            while k + 1 < n.count, path.points.count < limits.maxPoints * 2 {
                if k == 0 { path.move(n[k], n[k + 1]) } else { path.line(n[k], n[k + 1]) }
                k += 2
            }
            if e.name == "polygon", k > 0 { path.close() }
        default:
            break
        }
        return path.joins ?? []
    }
}

struct PathSink {
    var points: [Float]
    var verbs: [UInt8]
    var joins: Set<Int>?
    var x: Double = 0, y: Double = 0
    var sx: Double = 0, sy: Double = 0

    mutating func move(_ px: Double, _ py: Double) {
        verbs.append(VectorVerb.move.rawValue)
        points.append(Float(px))
        points.append(Float(py))
        x = px; y = py; sx = px; sy = py
    }

    mutating func line(_ px: Double, _ py: Double) {
        verbs.append(VectorVerb.line.rawValue)
        points.append(Float(px))
        points.append(Float(py))
        x = px; y = py
    }

    mutating func cubic(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ px: Double, _ py: Double) {
        verbs.append(VectorVerb.cubic.rawValue)
        points.append(Float(a))
        points.append(Float(b))
        points.append(Float(c))
        points.append(Float(d))
        points.append(Float(px))
        points.append(Float(py))
        x = px; y = py
    }

    mutating func quad(_ a: Double, _ b: Double, _ px: Double, _ py: Double) {
        verbs.append(VectorVerb.quad.rawValue)
        points.append(Float(a))
        points.append(Float(b))
        points.append(Float(px))
        points.append(Float(py))
        x = px; y = py
    }

    mutating func close() {
        verbs.append(VectorVerb.close.rawValue)
        x = sx; y = sy
    }

    static let kappa = 0.5522847498307936

    mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) {
        let kx = rx * PathSink.kappa, ky = ry * PathSink.kappa
        move(cx + rx, cy)
        cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
        cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
        cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
        cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
        joins?.insert(verbs.count - 1)
        close()
    }

    mutating func rect(_ x0: Double, _ y0: Double, _ w: Double, _ h: Double, _ rx: Double, _ ry: Double) {
        guard rx > 0, ry > 0 else {
            move(x0, y0); line(x0 + w, y0); line(x0 + w, y0 + h); line(x0, y0 + h); close()
            return
        }
        let kx = rx * (1 - PathSink.kappa), ky = ry * (1 - PathSink.kappa)
        move(x0 + rx, y0)
        line(x0 + w - rx, y0)
        cubic(x0 + w - kx, y0, x0 + w, y0 + ky, x0 + w, y0 + ry)
        line(x0 + w, y0 + h - ry)
        cubic(x0 + w, y0 + h - ky, x0 + w - kx, y0 + h, x0 + w - rx, y0 + h)
        line(x0 + rx, y0 + h)
        cubic(x0 + kx, y0 + h, x0, y0 + h - ky, x0, y0 + h - ry)
        line(x0, y0 + ry)
        cubic(x0, y0 + ky, x0 + kx, y0, x0 + rx, y0)
        joins?.insert(verbs.count - 1)
        close()
    }

    mutating func parse(_ d: String, maxPoints: Int) -> Bool {
        var s = NumberScanner(d)
        var command: UInt8 = 0
        var lastCubic: (Double, Double)?
        var lastQuad: (Double, Double)?
        let start = points.count
        var opened = false
        while true {
            s.skipSeparators()
            if s.atEnd { return true }
            guard points.count - start < maxPoints else { return false }
            let save = s.i
            if let l = s.letter() {
                command = l
            } else {
                s.i = save
                guard command != 0, command | 0x20 != UInt8(ascii: "z") else { return false }
            }
            let rel = command >= UInt8(ascii: "a")
            let ox = rel ? x : 0, oy = rel ? y : 0
            let upper = command & ~0x20
            if upper != UInt8(ascii: "M"), !opened {
                if upper == UInt8(ascii: "Z") { continue }
                return false
            }
            var nextCubic: (Double, Double)?
            var nextQuad: (Double, Double)?
            switch upper {
            case UInt8(ascii: "M"):
                guard let a = s.number(), let b = s.number() else { return false }
                move(ox + a, oy + b)
                opened = true
                command = rel ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "L"):
                guard let a = s.number(), let b = s.number() else { return false }
                line(ox + a, oy + b)
            case UInt8(ascii: "H"):
                guard let a = s.number() else { return false }
                line(ox + a, y)
            case UInt8(ascii: "V"):
                guard let b = s.number() else { return false }
                line(x, oy + b)
            case UInt8(ascii: "C"):
                guard let a = s.number(), let b = s.number(), let c1 = s.number(), let d1 = s.number(), let e = s.number(), let f = s.number() else { return false }
                cubic(ox + a, oy + b, ox + c1, oy + d1, ox + e, oy + f)
                nextCubic = (ox + c1, oy + d1)
            case UInt8(ascii: "S"):
                guard let c1 = s.number(), let d1 = s.number(), let e = s.number(), let f = s.number() else { return false }
                let r = lastCubic.map { (2 * x - $0.0, 2 * y - $0.1) } ?? (x, y)
                cubic(r.0, r.1, ox + c1, oy + d1, ox + e, oy + f)
                nextCubic = (ox + c1, oy + d1)
            case UInt8(ascii: "Q"):
                guard let a = s.number(), let b = s.number(), let e = s.number(), let f = s.number() else { return false }
                quad(ox + a, oy + b, ox + e, oy + f)
                nextQuad = (ox + a, oy + b)
            case UInt8(ascii: "T"):
                guard let e = s.number(), let f = s.number() else { return false }
                let r = lastQuad.map { (2 * x - $0.0, 2 * y - $0.1) } ?? (x, y)
                quad(r.0, r.1, ox + e, oy + f)
                nextQuad = r
            case UInt8(ascii: "A"):
                guard let rx = s.number(), let ry = s.number(), let phi = s.number(), let large = s.flag(), let sweep = s.flag(), let e = s.number(), let f = s.number() else { return false }
                arc(rx, ry, phi, large, sweep, ox + e, oy + f)
            case UInt8(ascii: "Z"):
                close()
            default:
                return false
            }
            lastCubic = nextCubic
            lastQuad = nextQuad
        }
    }

    mutating func arc(_ rx0: Double, _ ry0: Double, _ angle: Double, _ large: Bool, _ sweep: Bool, _ x2: Double, _ y2: Double) {
        let x1 = x, y1 = y
        if x1 == x2 && y1 == y2 { return }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { line(x2, y2); return }
        let phi = angle * .pi / 180
        let cphi = cos(phi), sphi = sin(phi)
        let dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2
        let x1p = cphi * dx2 + sphi * dy2
        let y1p = -sphi * dx2 + cphi * dy2
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let k = lambda.squareRoot()
            rx *= k
            ry *= k
        }
        let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coef = den > 0 ? max(0, num / den).squareRoot() : 0
        if large == sweep { coef = -coef }
        let cxp = coef * rx * y1p / ry
        let cyp = -coef * ry * x1p / rx
        let cx = cphi * cxp - sphi * cyp + (x1 + x2) / 2
        let cy = sphi * cxp + cphi * cyp + (y1 + y2) / 2
        func angleBetween(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry
        let theta1 = angleBetween(1, 0, ux, uy)
        var delta = angleBetween(ux, uy, vx, vy)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        guard delta.isFinite else { line(x2, y2); return }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(segments)
        let t = 4.0 / 3 * tan(step / 4)
        func map(_ px: Double, _ py: Double) -> (Double, Double) {
            (cx + rx * px * cphi - ry * py * sphi, cy + rx * px * sphi + ry * py * cphi)
        }
        var a = theta1
        for k in 0..<segments {
            let b = a + step
            let (ca, sa, cb, sb) = (cos(a), sin(a), cos(b), sin(b))
            let c1 = map(ca - t * sa, sa + t * ca)
            let c2 = map(cb + t * sb, sb - t * cb)
            let end = k == segments - 1 ? (x2, y2) : map(cb, sb)
            cubic(c1.0, c1.1, c2.0, c2.1, end.0, end.1)
            if k + 1 < segments { joins?.insert(verbs.count - 1) }
            a = b
        }
    }
}

private extension VectorContent {
    func outlineLength(_ n: VectorNode) -> Double {
        var total = 0.0
        var start = SIMD2<Double>.zero, last = start
        func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { hypot(a.x - b.x, a.y - b.y) }
        steps(n) { verb, points in
            let p = points.map { SIMD2($0.x, $0.y) }
            let origin = last
            last = p.last ?? start
            switch verb {
            case .move: start = last
            case .line, .close: total += distance(origin, last)
            case .quad, .cubic:
                let steps = 64
                var from = origin
                for step in 1...steps {
                    let t = Double(step) / Double(steps), u = 1 - t
                    let first = u * origin + t * p[0], second = u * p[0] + t * p[1]
                    var to = u * first + t * second
                    if verb == .cubic { to = u * to + t * (u * second + t * (u * p[1] + t * p[2])) }
                    total += distance(from, to)
                    from = to
                }
            }
        }
        return total
    }
}
