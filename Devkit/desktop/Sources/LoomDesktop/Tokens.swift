import Foundation
import LoomCore

final class TokenList {
    struct Token {
        let id: Int
        let part: UInt32
        let title: String
        let label: TextBlock
        let frame: CGRect
        let text: CGPoint
        let clear: CGRect
    }

    struct Hit {
        let token: Token
        let clears: Bool
    }

    enum Step { case select(UInt32?), remove(Token, next: UInt32?) }

    static let tallest: CGFloat = 108
    private static let row: CGFloat = 22
    private static let gap = CGSize(width: 5, height: 4)
    private static let chrome: CGFloat = 34
    private static let titleInset: CGFloat = 9
    private static let clearInset: CGFloat = 8
    private static let clearSide: CGFloat = 13

    let tokens: [Token]
    let input: CGRect
    let height: CGFloat
    var query = ""
    var typed: String?
    var removed: Set<UInt32> = []
    private let source: Value
    private let lastPart: UInt32
    private let width: CGFloat
    private let mirrored: Bool

    init(_ e: Element, _ type: Typesetter, width: CGFloat, after old: TokenList?) {
        source = e.style.steps
        self.width = width
        let mirrored = e.rightToLeft
        self.mirrored = mirrored
        let items = Self.read(source), face = Face(family: Palette.system, size: 14, weight: Palette.weight("regular"))
        let room = Double(max(0, width - Self.gap.width * 2 - Self.chrome))
        let labels = items.map { item in
            let whole = type.line(item.title, face, Ink(0, 0, 0))
            return Double(whole.size.width) <= room ? whole : type.line(item.title, face, Ink(0, 0, 0), width: room)
        }
        var known = Dictionary(grouping: (old?.tokens ?? []).reversed(), by: \.id), last = old?.lastPart ?? 0
        let parts = items.map { item in
            if let part = known[item.id]?.popLast()?.part { return part }
            last = last == .max ? 1 : last + 1
            return last
        }
        lastPart = last
        func placed(_ rect: CGRect) -> CGRect { mirrored ? CGRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) : rect }
        let widths = labels.map { $0.size.width + Self.chrome }, places = Self.place(widths, in: width)
        tokens = items.indices.map { i in
            let at = places.origins[i], text = labels[i].size
            return Token(id: items[i].id, part: parts[i], title: items[i].title, label: labels[i], frame: placed(CGRect(origin: at, size: CGSize(width: widths[i], height: Self.row))),
                         text: placed(CGRect(origin: CGPoint(x: at.x + Self.titleInset, y: at.y + ((Self.row - text.height) / 2).rounded()), size: text)).origin,
                         clear: placed(CGRect(x: at.x + widths[i] - Self.clearInset - Self.clearSide, y: at.y + (Self.row - Self.clearSide) / 2, width: Self.clearSide, height: Self.clearSide)))
        }
        let end = places.end
        input = placed(CGRect(x: end.x + Self.gap.width, y: end.y, width: max(0, width - end.x - Self.gap.width * 2), height: Self.row))
        height = max(30, end.y + Self.row + Self.gap.height)
    }

    static func read(_ value: Value) -> [(id: Int, title: String)] {
        (value.asList ?? []).enumerated().map { index, item in
            let fields = item.fields, title = fields.map { $0["title"]?.text ?? $0["name"]?.text ?? "" } ?? item.text
            return (fields?["id"]?.asInt ?? index, title.split(whereSeparator: \.isNewline).joined(separator: " "))
        }
    }

    static func place(_ widths: [CGFloat], in width: CGFloat) -> (origins: [CGPoint], end: CGPoint) {
        var origins: [CGPoint] = [], at = CGPoint(x: gap.width, y: gap.height)
        for (index, own) in widths.enumerated() {
            origins.append(at)
            at.x += own + gap.width
            let next = index + 1 < widths.count ? widths[index + 1] : min(80, width / 3)
            if width - (at.x + next + gap.width) < gap.width { at = CGPoint(x: gap.width, y: at.y + row + gap.height) }
        }
        return (origins, at)
    }

    static func hint(_ e: Element) -> String { e.kind == .tokenField && e.style.steps.asList?.isEmpty == false ? "" : e.style.placeholder }

    static func face(_ e: Element, _ palette: Palette) -> Face {
        e.kind == .tokenField ? Face(family: Palette.system, size: 13, weight: Palette.weight("regular")) : palette.face(e.effectiveFont)
    }

    func suits(_ e: Element, width: CGFloat) -> Bool { width == self.width && e.rightToLeft == mirrored && e.style.steps == source }

    func adds(to old: TokenList) -> Bool { !Set(tokens.map(\.id)).isSubset(of: old.tokens.map(\.id)) }

    func overflow(_ e: Element) -> CGFloat { max(0, height + e.style.padding.vertical - e.frame.height) }

    func origin(_ e: Element) -> CGPoint {
        let padding = e.style.padding
        return CGPoint(x: padding.leading, y: padding.top - min(max(0, e.scrollOffset.y), overflow(e)))
    }

    func area(_ e: Element) -> CGRect {
        let origin = origin(e)
        return input.offsetBy(dx: origin.x, dy: origin.y)
    }

    func hit(_ p: CGPoint, in e: Element) -> Hit? {
        let origin = origin(e), at = CGPoint(x: p.x - origin.x, y: p.y - origin.y)
        return tokens.last { $0.frame.contains(at) && !removed.contains($0.part) }.map { Hit(token: $0, clears: $0.clear.contains(at)) }
    }

    func reveal(_ part: UInt32?, in e: Element) {
        let over = overflow(e), offset = min(max(0, e.scrollOffset.y), over)
        guard over > 0 else { return }
        let frame = tokens.first { $0.part == part }?.frame ?? input, top = e.style.padding.top + frame.minY - Self.gap.height
        e.scrollOffset.y = min(over, max(0, min(top, max(offset, top + Self.row + Self.gap.height * 2 - e.frame.height))))
    }

    func step(_ key: String, from selected: UInt32?, typed: Bool) -> Step? {
        let tokens = removed.isEmpty ? tokens : tokens.filter { !removed.contains($0.part) }
        let index = selected.flatMap { part in tokens.firstIndex { $0.part == part } }
        switch key {
        case mirrored ? "right" : "left":
            guard index != nil || !mirrored || !typed else { return nil }
            guard let last = tokens.last else { return nil }
            return .select(index.map { tokens[max(0, $0 - 1)].part } ?? last.part)
        case mirrored ? "left" : "right":
            return index.map { .select($0 + 1 < tokens.count ? tokens[$0 + 1].part : nil) }
        case "backspace":
            guard let index else { return tokens.last.map { .select($0.part) } }
            return .remove(tokens[index], next: index + 1 < tokens.count ? tokens[index + 1].part : nil)
        default: return nil
        }
    }
}

extension Typesetter {
    func tokens(_ e: Element, width: CGFloat) -> TokenList {
        let old = e.textLayout as? TokenList, text = e.style.text
        if let old, old.suits(e, width: width) {
            old.query = text
            return old
        }
        let made = TokenList(e, self, width: width, after: old)
        made.query = text
        e.textLayout = made
        if let old, made.adds(to: old) { grown.append((e, (old.typed ?? old.query) == text, old.overflow(e))) }
        return made
    }

    func tokens(_ e: Element) -> TokenList { tokens(e, width: max(0, e.frame.width - e.style.padding.horizontal)) }
}

extension Painter {
    func tokens(_ e: Element, _ c: Canvas, _ bounds: CGRect, input: (Canvas) -> Void) {
        let list = type.tokens(e), s = e.style
        (list.typed, list.removed) = (nil, [])
        e.contentSize = CGSize(width: bounds.width, height: list.height + s.padding.vertical)
        if e.scrollOffset.y > e.maxScrollOffset { e.scrollOffset.y = e.maxScrollOffset }
        if !s.stripWheel { c.fill(bounds, Radii(10).clamped(bounds.size), palette.ink(.token("surface"), "surface")) }
        let origin = list.origin(e), visible = CGRect(x: -origin.x, y: -origin.y, width: bounds.width, height: bounds.height)
        let failed = Set((s.markers.asList ?? []).compactMap(\.asInt)), selected = field?.element === e ? field?.token : nil
        let accent = palette.ink(.token("accent"), "accent"), red = palette.ink(.token("red"), "red"), text = palette.ink(.token("accentText"), "accentText")
        let chosen = palette.colors["accentSelect"] ?? accent.shaded(0.85), chosenRed = Ink(red.r + 0.1, red.g + 0.1, red.b + 0.1, red.a)
        c.clipping(bounds, Radii()) { clipped in
            var inner = clipped
            inner.t = Affine.translation(Double(origin.x), Double(origin.y)).then(clipped.t)
            for token in list.tokens where token.frame.intersects(visible) {
                let isFailed = failed.contains(token.id), isSelected = token.part == selected
                inner.fill(token.frame, Radii(Double(token.frame.height) / 2), isSelected ? isFailed ? chosenRed : chosen : isFailed ? red : accent)
                inner.text(token.label, x: Double(token.text.x), y: Double(token.text.y), width: Double(token.label.size.width), align: .start, tint: text)
                icon(.clear, inner, token.clear, text.faded(0.7))
            }
            input(clipped)
        }
    }
}

extension Access {
    func tokens(_ e: Element) -> [Node] {
        let selected = field?.element === e ? field?.token : nil
        return type.tokens(e).tokens.map { token in
            Node(element: e, screen: screen, part: token.part, role: .button, frame: shown(token.frame, in: e), label: token.title,
                 enabled: !e.style.disabled, selected: token.part == selected, allowed: e.style.disabled ? [.reveal] : [.press, .reveal])
        }
    }

    func shown(_ rect: CGRect, in e: Element) -> CGRect {
        let origin = type.tokens(e).origin(e), shown = rect.offsetBy(dx: origin.x, dy: origin.y).intersection(CGRect(origin: .zero, size: e.frame.size))
        return shown.isEmpty ? .zero : place(e).bounds(shown)
    }
}
