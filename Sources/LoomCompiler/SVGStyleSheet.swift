import Foundation

struct SVGStyleSheet {
    private enum Combinator { case descendant, child }
    private enum Outcome { case matched, failed, exhausted }

    private struct Compound {
        var type: String?
        var isRoot = false
        var ids: [String] = []
        var classes: [String] = []
        var attributes: [(name: String, value: String?)] = []

        var specificity: Int {
            let middle = classes.count + attributes.count + (isRoot ? 1 : 0)
            return (min(ids.count, 1023) << 20) | (min(middle, 1023) << 10) | (type == nil ? 0 : 1)
        }

        func matches(_ node: Node, isRoot: Bool) -> Bool {
            if let type, type != node.element.name { return false }
            if self.isRoot, !isRoot { return false }
            let attrs = node.element.attrs
            return ids.allSatisfy { attrs["id"] == $0 } && classes.allSatisfy(node.classes.contains)
                && attributes.allSatisfy { name, value in attrs[name].map { value == nil || $0 == value } ?? false }
        }
    }

    private struct Declaration {
        let name: String
        let value: String
        let isImportant: Bool
    }

    private struct Rule {
        let compounds: [Compound]
        let combinators: [Combinator]
        let specificity: Int
        let declarations: [Declaration]
    }

    private struct Node {
        let element: XMLElement
        let classes: [String]

        init(_ element: XMLElement) {
            self.element = element
            classes = element.attrs["class"]?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        }
    }

    private static let properties: Set<String> = [
        "color", "fill", "fill-opacity", "fill-rule", "clip-rule", "clip-path", "stroke", "stroke-opacity", "stroke-width", "stroke-linecap",
        "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "paint-order", "opacity", "display", "visibility", "stop-color",
        "stop-opacity", "filter", "mask", "transform-origin", "transform-box", "font-size", "overflow", "marker", "marker-start", "marker-mid", "marker-end",
    ]
    static let paints: Set<String> = ["color", "fill", "stroke", "stop-color"]

    static func expandedNames(_ name: String) -> [String] {
        name == "marker" ? ["marker-start", "marker-mid", "marker-end"] : [name]
    }

    private static let maximumCompounds = 16
    private static let maximumNesting = 8

    private(set) var warnings: [String] = []
    private var rules: [Rule] = []
    private var byID: [String: [Int]] = [:]
    private var byClass: [String: [Int]] = [:]
    private var byType: [String: [Int]] = [:]
    private var universal: [Int] = []
    private let maximumSteps: Int
    private var steps = 0

    init(maximumSteps: Int) { self.maximumSteps = maximumSteps }

    mutating func add(_ element: XMLElement) {
        let type = (element.attrs["type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard type.isEmpty || type == "text/css" else {
            warnings.append("style sheets of type \(type.prefix(32)) are ignored")
            return
        }
        guard applies(media: element.attrs["media"] ?? "") else { return }
        let css = Self.withoutComments(Array(element.text.utf8))
        parseBlocks(css, 0..<css.count, nesting: 0)
    }

    mutating func apply(to root: XMLElement) throws {
        guard !rules.isEmpty else { return }
        var styled: [(XMLElement, [String: Declaration])] = []
        var path: [Node] = []
        try collect(root, &path, &styled)
        for (element, winners) in styled { Self.write(winners, to: element) }
    }

    private mutating func collect(_ element: XMLElement, _ path: inout [Node], _ styled: inout [(XMLElement, [String: Declaration])]) throws {
        let node = Node(element)
        path.append(node)
        defer { path.removeLast() }
        var candidates = Set(universal)
        candidates.formUnion(byType[element.name] ?? [])
        if let id = element.attrs["id"] { candidates.formUnion(byID[id] ?? []) }
        for name in node.classes { candidates.formUnion(byClass[name] ?? []) }
        var matched: [Int] = []
        for index in candidates {
            if try match(rules[index], 0, path, path.count - 1) == .matched { matched.append(index) }
        }
        matched.sort { (rules[$0].specificity, $0) < (rules[$1].specificity, $1) }
        var winners: [String: Declaration] = [:]
        for index in matched {
            for declaration in rules[index].declarations {
                if let known = winners[declaration.name], known.isImportant, !declaration.isImportant { continue }
                winners[declaration.name] = declaration
            }
        }
        if !winners.isEmpty { styled.append((element, winners)) }
        for child in element.children { try collect(child, &path, &styled) }
    }

    private mutating func match(_ rule: Rule, _ position: Int, _ path: [Node], _ depth: Int) throws -> Outcome {
        steps += 1
        guard steps <= maximumSteps else { throw SVGError(message: "style sheets need more than \(maximumSteps) matching steps") }
        guard rule.compounds[position].matches(path[depth], isRoot: depth == 0) else { return .failed }
        guard position < rule.combinators.count else { return .matched }
        switch rule.combinators[position] {
        case .child:
            return depth > 0 ? try match(rule, position + 1, path, depth - 1) : .exhausted
        case .descendant:
            for ancestor in stride(from: depth - 1, through: 0, by: -1) {
                let outcome = try match(rule, position + 1, path, ancestor)
                if outcome != .failed { return outcome }
            }
            return .exhausted
        }
    }

    static func stripImportant(_ value: String) -> (value: String, isImportant: Bool) {
        guard let mark = value.lastIndex(of: "!"),
              value[value.index(after: mark)...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "important" else {
            return (value, false)
        }
        return (value[..<mark].trimmingCharacters(in: .whitespacesAndNewlines), true)
    }

    private static func write(_ winners: [String: Declaration], to element: XMLElement) {
        let inline = withoutComments(Array((element.attrs["style"] ?? "").utf8))
        let fixed = Set(inlineDeclarations(inline).compactMap { part -> String? in
            guard let colon = part.firstIndex(of: ":"), Self.stripImportant(String(part[part.index(after: colon)...])).isImportant else { return nil }
            return part[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        var important = ""
        for (name, declaration) in winners {
            if !declaration.isImportant {
                element.attrs[name] = declaration.value
            } else if !fixed.contains(name) {
                important += "\(name):\(declaration.value)!important;"
            }
        }
        if !important.isEmpty { element.attrs["style"] = important + String(decoding: inline, as: UTF8.self) }
    }

    private mutating func applies(media: String) -> Bool {
        let queries = media.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if queries.isEmpty || queries.contains(where: { $0.isEmpty || $0 == "all" || $0 == "screen" }) { return true }
        if queries.contains(where: { $0 != "print" }) { warnings.append("media conditions in style sheets are ignored with their rules") }
        return false
    }

    private mutating func parseBlocks(_ css: [UInt8], _ range: Range<Int>, nesting: Int) {
        var start = range.lowerBound
        while start < range.upperBound {
            while start < range.upperBound, Self.isSpace(css[start]) { start += 1 }
            let isAtRule = start < range.upperBound && css[start] == UInt8(ascii: "@")
            let end = Self.end(css, start..<range.upperBound) { $0 == UInt8(ascii: "{") || isAtRule && $0 == UInt8(ascii: ";") }
            let prelude = Self.string(css, start..<end)
            guard end < range.upperBound, css[end] == UInt8(ascii: "{") else {
                if prelude.lowercased().hasPrefix("@import") { warnings.append("external references are ignored") }
                start = end + 1
                continue
            }
            let close = Self.closingBrace(css, end + 1..<range.upperBound)
            if isAtRule {
                parseAtRule(prelude, css, end + 1..<close, nesting: nesting)
            } else {
                parseRule(prelude, css, end + 1..<close)
            }
            start = close + 1
        }
    }

    private mutating func parseAtRule(_ prelude: String, _ css: [UInt8], _ body: Range<Int>, nesting: Int) {
        let name = String(prelude.prefix { !$0.isWhitespace && $0 != "(" }).lowercased()
        switch name {
        case "@media":
            guard nesting < Self.maximumNesting, applies(media: String(prelude.dropFirst(name.count))) else { return }
            parseBlocks(css, body, nesting: nesting + 1)
        case "@font-face", "@page": break
        case "@keyframes", "@-webkit-keyframes": warnings.append("SVG animations are ignored; animate with Loom modifiers")
        default: warnings.append("\(name.prefix(32)) rules in style sheets are ignored")
        }
    }

    private mutating func parseRule(_ prelude: String, _ css: [UInt8], _ body: Range<Int>) {
        let declarations = parseDeclarations(css, body)
        guard !declarations.isEmpty else { return }
        let source = Array(prelude.utf8)
        var start = 0
        while start <= source.count {
            let end = Self.end(source, start..<source.count) { $0 == UInt8(ascii: ",") }
            if let (compounds, combinators) = Self.selector(source[start..<end]) {
                add(Rule(compounds: compounds, combinators: combinators, specificity: compounds.reduce(0) { $0 + $1.specificity }, declarations: declarations))
            } else {
                warnings.append("the style selector \(Self.string(source, start..<end).prefix(48)) is not supported and is ignored")
            }
            start = end + 1
        }
    }

    private mutating func add(_ rule: Rule) {
        let index = rules.count
        rules.append(rule)
        let subject = rule.compounds[0]
        if let id = subject.ids.first {
            byID[id, default: []].append(index)
        } else if let name = subject.classes.first {
            byClass[name, default: []].append(index)
        } else if let type = subject.type {
            byType[type, default: []].append(index)
        } else {
            universal.append(index)
        }
    }

    private mutating func parseDeclarations(_ css: [UInt8], _ body: Range<Int>) -> [Declaration] {
        var out: [Declaration] = []
        var start = body.lowerBound
        while start < body.upperBound {
            let end = Self.end(css, start..<body.upperBound) { $0 == UInt8(ascii: ";") }
            let text = Self.string(css, start..<end)
            start = end + 1
            guard let colon = text.firstIndex(of: ":"), !text.contains("{"), !text.contains(";") else { continue }
            let name = text[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let (value, isImportant) = Self.stripImportant(text[text.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines))
            if name == "transform" { warnings.append("transform in style sheets is ignored; use the transform attribute") }
            guard Self.properties.contains(name), !value.isEmpty else { continue }
            guard !Self.paints.contains(name) || Self.isPaint(value) else {
                warnings.append("unknown paint \(value.prefix(32))")
                continue
            }
            for property in Self.expandedNames(name) {
                out.append(Declaration(name: property, value: value, isImportant: isImportant))
            }
        }
        return out
    }

    private static func selector(_ source: ArraySlice<UInt8>) -> ([Compound], [Combinator])? {
        var compounds: [Compound] = []
        var combinators: [Combinator] = []
        var pending: Combinator?
        var i = source.startIndex
        while true {
            let start = i
            while i < source.endIndex, isSpace(source[i]) { i += 1 }
            guard i < source.endIndex else { break }
            if source[i] == UInt8(ascii: ">") {
                guard !compounds.isEmpty, pending == nil else { return nil }
                pending = .child
                i += 1
                continue
            }
            if !compounds.isEmpty {
                guard pending != nil || i > start else { return nil }
                combinators.append(pending ?? .descendant)
                pending = nil
            }
            guard compounds.count < maximumCompounds, let next = compound(source, &i) else { return nil }
            compounds.append(next)
        }
        guard !compounds.isEmpty, pending == nil else { return nil }
        return (compounds.reversed(), combinators.reversed())
    }

    private static func compound(_ source: ArraySlice<UInt8>, _ i: inout Int) -> Compound? {
        var out = Compound()
        let start = i
        if source[i] == UInt8(ascii: "*") {
            i += 1
        } else {
            out.type = identifier(source, &i)
        }
        while i < source.endIndex {
            let mark = source[i]
            if mark == UInt8(ascii: ".") || mark == UInt8(ascii: "#") {
                i += 1
                guard let name = identifier(source, &i) else { return nil }
                if mark == UInt8(ascii: ".") { out.classes.append(name) } else { out.ids.append(name) }
            } else if mark == UInt8(ascii: ":") {
                i += 1
                guard identifier(source, &i) == "root" else { return nil }
                out.isRoot = true
            } else if mark == UInt8(ascii: "[") {
                guard let test = attribute(source, &i) else { return nil }
                out.attributes.append(test)
            } else {
                break
            }
        }
        return i > start ? out : nil
    }

    private static func attribute(_ source: ArraySlice<UInt8>, _ i: inout Int) -> (name: String, value: String?)? {
        var close = i + 1
        while close < source.endIndex, source[close] != UInt8(ascii: "]") {
            if isQuote(source[close]) {
                let quote = source[close]
                close += 1
                while close < source.endIndex, source[close] != quote {
                    close += source[close] == UInt8(ascii: "\\") ? 2 : 1
                }
                close = min(close + 1, source.endIndex)
            } else {
                close += 1
            }
        }
        guard close < source.endIndex else { return nil }
        let text = string(source, i + 1..<close)
        i = close + 1
        guard let equals = text.firstIndex(of: "=") else { return isName(text) ? (text, nil) : nil }
        let name = text[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
        var value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if let quote = value.first, quote == "\"" || quote == "'" {
            guard value.count >= 2, value.last == quote else { return nil }
            value = String(value.dropFirst().dropLast())
        } else if !isName(value) {
            return nil
        }
        return isName(name) && !value.contains("\\") ? (name, value) : nil
    }

    static func isPaint(_ value: String) -> Bool {
        let lower = value.lowercased()
        return ["none", "inherit"].contains(lower) || ["url(", "var(", "context-"].contains(where: lower.hasPrefix) || SVGBuilder.color(value, current: 0) != nil
    }

    private static func isName(_ text: String) -> Bool { !text.isEmpty && text.utf8.allSatisfy { isNameByte($0) || $0 == UInt8(ascii: ":") } }

    private static func identifier(_ source: ArraySlice<UInt8>, _ i: inout Int) -> String? {
        let start = i
        guard i < source.endIndex, !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(source[i]) else { return nil }
        while i < source.endIndex, isNameByte(source[i]) { i += 1 }
        return i > start ? String(decoding: source[start..<i], as: UTF8.self) : nil
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), 0x80...: return true
        default: return false
        }
    }

    private static func isSpace(_ byte: UInt8) -> Bool { XMLReader.isSpace(byte) || byte == 0x0c }

    private static func string<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ range: Range<Int>) -> String where Bytes.Element == UInt8, Bytes.Index == Int {
        String(decoding: bytes[range], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func pastString(_ css: [UInt8], _ i: Int, _ limit: Int) -> Int {
        var k = i + 1
        while k < limit, css[k] != css[i] { k += css[k] == UInt8(ascii: "\\") ? 2 : 1 }
        return min(k + 1, limit)
    }

    private static func isQuote(_ byte: UInt8) -> Bool { byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") }

    private static func end(_ css: [UInt8], _ range: Range<Int>, where stops: (UInt8) -> Bool) -> Int {
        var i = range.lowerBound
        var brackets = 0
        while i < range.upperBound {
            let byte = css[i]
            if isQuote(byte) { i = pastString(css, i, range.upperBound); continue }
            if byte == UInt8(ascii: "(") || byte == UInt8(ascii: "[") { brackets += 1 }
            if byte == UInt8(ascii: ")") || byte == UInt8(ascii: "]") { brackets = max(0, brackets - 1) }
            if brackets == 0, stops(byte) { return i }
            i += 1
        }
        return range.upperBound
    }

    static func inlineDeclarations(_ css: [UInt8]) -> [String] {
        var declarations: [String] = []
        var start = 0
        while start < css.count {
            let stop = end(css, start..<css.count) { $0 == UInt8(ascii: ";") }
            declarations.append(string(css, start..<stop))
            start = stop + 1
        }
        return declarations
    }

    private static func closingBrace(_ css: [UInt8], _ range: Range<Int>) -> Int {
        var i = range.lowerBound
        var depth = 0
        while i < range.upperBound {
            let byte = css[i]
            if isQuote(byte) { i = pastString(css, i, range.upperBound); continue }
            if byte == UInt8(ascii: "{") { depth += 1 }
            if byte == UInt8(ascii: "}") {
                if depth == 0 { return i }
                depth -= 1
            }
            i += 1
        }
        return range.upperBound
    }

    static func withoutComments(_ css: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(css.count)
        var i = 0
        while i < css.count {
            if isQuote(css[i]) {
                let end = pastString(css, i, css.count)
                out += css[i..<end]
                i = end
            } else if css[i...].starts(with: "/*".utf8) {
                i += 2
                while i < css.count, !css[i...].starts(with: "*/".utf8) { i += 1 }
                i = min(i + 2, css.count)
                out.append(0x20)
            } else if css[i...].starts(with: "<!--".utf8) {
                i += 4
            } else if css[i...].starts(with: "-->".utf8) {
                i += 3
            } else {
                out.append(css[i])
                i += 1
            }
        }
        return out
    }
}
