import Foundation
import LoomCore

struct TextSelection {
    enum Unit { case character, word, paragraph, whole }

    weak var element: Element?
    let text: String
    let unit: Unit
    let anchor: Range<Int>
    private(set) var range: Range<Int>

    init(_ element: Element, _ text: String, at offset: Int, by unit: Unit) {
        (self.element, self.text, self.unit) = (element, text, unit)
        anchor = Self.span(text, offset, unit)
        range = anchor
    }

    init(_ element: Element, _ text: String, _ range: Range<Int>, by unit: Unit = .character) {
        (self.element, self.text, self.unit, anchor, self.range) = (element, text, unit, range, range)
    }

    mutating func extend(to offset: Int) {
        let reached = Self.span(text, offset, unit)
        range = min(anchor.lowerBound, reached.lowerBound)..<max(anchor.upperBound, reached.upperBound)
    }

    mutating func grow(to offset: Int) {
        let at = Self.span(text, offset, .character).lowerBound
        range = min(range.lowerBound, at)..<max(range.upperBound, at)
    }

    var selected: String { Self.part(text, range) }

    static func part(_ text: String, _ range: Range<Int>) -> String { String(decoding: Array(text.utf8)[range], as: UTF8.self) }

    static func span(_ text: String, _ offset: Int, _ unit: Unit) -> Range<Int> {
        let bytes = text.utf8, limit = bytes.count
        let at = max(0, min(limit, offset))
        if unit == .whole { return 0..<limit }
        var index = text.startIndex
        while index < text.endIndex, bytes.distance(from: bytes.startIndex, to: text.index(after: index)) <= at { index = text.index(after: index) }
        func place(_ i: String.Index) -> Int { bytes.distance(from: bytes.startIndex, to: i) }
        if unit == .character { return place(index)..<place(index) }
        if index == text.endIndex, index > text.startIndex { index = text.index(before: index) }
        guard index < text.endIndex else { return 0..<0 }
        let matches: (String.Index) -> Bool = unit == .paragraph ? { !text[$0].isNewline } : { LoomTextEdit.isWord(text, $0) }
        guard matches(index) else { return place(index)..<place(text.index(after: index)) }
        var low = index, high = text.index(after: index)
        while low > text.startIndex, matches(text.index(before: low)) { low = text.index(before: low) }
        while high < text.endIndex, matches(high) { high = text.index(after: high) }
        return place(low)..<place(high)
    }
}

extension Typesetter {
    struct Placed {
        let content: Content
        let block: TextBlock
        let align: Align
        let width: Double
        let origin: CGPoint

        var text: String { content.spans.map(\.text).joined() }

        func covers(_ p: CGPoint) -> Bool {
            guard block.lines > 0, p.y >= origin.y, p.y <= origin.y + block.size.height, !isHeader(p) else { return false }
            let line = line(p), lead = Double(origin.x) + block.lead(line, width: width, align: align)
            return Double(p.x) >= lead && Double(p.x) <= lead + block.widths[line]
        }

        func span(of link: Mark) -> Range<Int> {
            let parts = link.start < link.end ? content.marks.filter { $0.link == link.link } : []
            let end = parts.reduce(link.end) { $1.start == $0 ? $1.end : $0 }
            return parts.reversed().reduce(link.start) { $1.end == $0 ? $1.start : $0 }..<end
        }

        private func line(_ p: CGPoint) -> Int { block.line(at: Double(p.y - origin.y)) }

        func offset(_ p: CGPoint, under: Bool = false) -> Int {
            guard block.lines > 0 else { return 0 }
            let line = line(p), x = Double(p.x - origin.x) - block.lead(line, width: width, align: align)
            let nearest = max(block.start(line), min(block.end(line), block.byte(line, x)))
            guard under, nearest > block.start(line) else { return nearest }
            let bytes = text.utf8, before = bytes.distance(from: bytes.startIndex, to: text.index(before: bytes.index(bytes.startIndex, offsetBy: nearest)))
            return nearest == block.end(line) || block.covers(line, before..<nearest, x) ? before : nearest
        }

        var backgrounds: [(figure: LoomBackgroundFigure, color: Ink)] {
            guard !content.backgrounds.isEmpty else { return [] }
            let lines = (0..<block.lines).map { line in
                (NSRange(location: block.start(line), length: block.end(line) - block.start(line)), CGPoint(x: block.lead(line, width: width, align: align), y: block.baselines[line]))
            }
            let lineHeight = content.lineHeight ?? (block.ascent + block.descent).rounded(.down)
            return LoomSpanBackground.figures(content.backgrounds, lines: lines, lineHeight: CGFloat(lineHeight), metrics: { block.lineMetrics[$0] }) { line, range, _ in
                let extent = block.extent(line, range.location..<NSMaxRange(range))
                return (CGFloat(extent.left), CGFloat(extent.right), CGFloat(extent.gap))
            }
        }

        func rects(_ range: Range<Int>) -> [CGRect] {
            block.rects(range.lowerBound, range.upperBound) { CGPoint(x: Double(origin.x) + block.lead($0, width: width, align: align), y: Double(origin.y)) }
        }
    }

    func placed(_ e: Element) -> Placed { placed(e, content: content(e)) }

    func placed(_ e: Element, content: Content) -> Placed {
        let s = e.style
        let width = e.frame.width - s.padding.horizontal, height = e.frame.height - s.padding.top - s.padding.bottom
        let block = block(e, content: content, width: width)
        return Placed(content: content, block: block, align: s.textAlign, width: Double(width),
                      origin: CGPoint(x: s.padding.leading, y: s.padding.top + max(0, ((height - block.size.height) / 2).rounded())))
    }
}
