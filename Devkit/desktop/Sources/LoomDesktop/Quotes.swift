import Foundation
import LoomCore

struct Quoted: Hashable {
    let range: NSRange
    let quote: LoomQuote
    let title: Span?
}

struct QuoteBox {
    let frame: CGRect
    let quote: LoomQuote
    let title: TextBlock?

    var header: CGRect? {
        title == nil ? nil : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: TextQuoteMetrics.headerBar)
    }
}

extension LoomRun {
    var opensHeader: Bool { quote.map { $0.link != nil && $0.header?.isEmpty == false } ?? false }
}

extension TextBlock {
    func shift(width: Double, align: Align) -> Double {
        let free = max(0, width - Double(size.width))
        switch align {
        case .center: return (free / 2).rounded()
        case .end: return free
        default: return 0
        }
    }
}

extension Typesetter.Content {
    var hasLinks: Bool { marks.contains { $0.link != nil } || quotes.contains { $0.title != nil && $0.quote.link != nil } }
}

extension Typesetter.Placed {
    var corner: CGPoint { CGPoint(x: Double(origin.x) + block.shift(width: width, align: align), y: Double(origin.y)) }

    func isHeader(_ p: CGPoint) -> Bool { block.quotes.contains { $0.header?.offsetBy(dx: corner.x, dy: corner.y).contains(p) ?? false } }

    var headers: [(text: String, target: String, frame: CGRect)] {
        block.quotes.compactMap { box in
            guard let target = box.quote.link, let frame = box.header else { return nil }
            return (box.quote.header ?? "", target, frame.offsetBy(dx: corner.x, dy: corner.y))
        }
    }
}

extension Typesetter {
    func quoted(_ rich: LoomRichText, _ font: FontSpec) -> [Quoted] {
        var font = font
        font.weight = "medium"
        return rich.quotes.map { range, quote in
            Quoted(range: range, quote: quote, title: quote.header.flatMap { $0.isEmpty ? nil : Span(text: $0, face: palette.face(font)) })
        }
    }
}

extension TextQuoteStripes {
    static func radius(_ bar: CGRect) -> CGFloat { min(TextQuoteMetrics.radius, bar.height / 2) }

    func shape(_ top: CGFloat, in bar: CGRect) -> [CGPoint] {
        let left = top + Self.slant, radius = Self.radius(bar)
        guard top < bar.minY + radius || left + height > bar.maxY - radius else {
            return [CGPoint(x: bar.minX, y: left), CGPoint(x: bar.maxX, y: top), CGPoint(x: bar.maxX, y: top + height), CGPoint(x: bar.minX, y: left + height)]
        }
        var columns = (0...4).map { step -> (x: CGFloat, corner: CGFloat) in
            let angle = CGFloat(step) * .pi / 8
            return (radius * (1 - cos(angle)), radius * (1 - sin(angle)))
        }
        if radius < bar.width { columns.append((bar.width, 0)) }
        var upper: [CGPoint] = [], lower: [CGPoint] = [], last: (point: CGPoint, room: CGFloat)?
        for (x, corner) in columns {
            let edge = left - Self.slant * x / bar.width, point = CGPoint(x: bar.minX + x, y: max(edge, bar.minY + corner))
            let room = min(edge + height, bar.maxY - corner) - point.y
            if let last, (last.room > 0) != (room > 0) {
                let part = last.room / (last.room - room)
                upper.append(CGPoint(x: last.point.x + (point.x - last.point.x) * part, y: last.point.y + (point.y - last.point.y) * part))
            }
            if room > 0 {
                upper.append(point)
                lower.append(CGPoint(x: point.x, y: point.y + room))
            }
            last = (point, room)
        }
        return upper + lower.reversed()
    }
}

extension Painter {
    private func bar(_ quote: LoomQuote, _ frame: CGRect, _ color: Ink, _ tertiary: Ink?, _ c: Canvas) {
        let bar = CGRect(x: frame.minX, y: frame.minY, width: TextQuoteMetrics.bar, height: frame.height), radius = TextQuoteStripes.radius(bar)
        func whole(_ ink: Ink) {
            if c.t.isStraight { return c.clipping(bar, Radii()) { $0.fill(frame, Radii(Double(radius)), ink) } }
            var corners = Radii()
            corners.tl = Double(radius)
            corners.bl = Double(radius)
            c.fill(bar, corners, ink)
        }
        guard let secondary = quote.secondary.map({ palette.ink($0, "accent") }) else { return whole(color) }
        let stripes = TextQuoteStripes(secondaryAlpha: CGFloat(secondary.a), hasTertiary: tertiary != nil)
        whole(stripes.isMonochrome ? color.faded(0.2) : color)
        func fill(_ ink: Ink, isTertiary: Bool) {
            for top in stripes.tops(in: bar, isTertiary: isTertiary) { c.fill(stripes.shape(top, in: bar), ink) }
        }
        fill(stripes.isMonochrome ? color : secondary, isTertiary: false)
        if let tertiary { fill(stripes.isMonochrome ? color.opaque(0.4) : tertiary, isTertiary: true) }
    }

    func quotes(_ placed: Typesetter.Placed, _ c: Canvas) {
        let radii = Radii(Double(TextQuoteMetrics.radius))
        for box in placed.block.quotes {
            let frame = box.frame.offsetBy(dx: placed.corner.x, dy: placed.corner.y), color = palette.ink(box.quote.color, "accent")
            let tertiary = box.quote.tertiary.map { palette.ink($0, "accent") }
            let fill = box.quote.code ? tertiary ?? color : color
            c.fill(frame, radii, fill.faded(box.quote.code ? 0.25 : 0.1))
            if let title = box.title, let header = box.header {
                var corners = radii
                corners.bl = 0
                corners.br = 0
                c.fill(CGRect(origin: frame.origin, size: header.size), corners, color.faded(0.2))
                let baseline = TextQuoteMetrics.headerBaseline(ascent: CGFloat(title.ascent), height: ceil(CGFloat(title.ascent + title.descent)))
                c.text(title, x: Double(frame.minX + TextQuoteMetrics.headerInset), y: Double(frame.minY + baseline) - (title.baselines.first ?? 0),
                       width: Double(title.size.width), align: .start, tint: color)
            }
            if let icon = box.quote.icon, let size = images.size(icon) {
                draw(icon, c, TextQuoteMetrics.icon(size, in: frame, hasHeader: box.title != nil), Radii(), mode: "stretch", current: color, tint: color)
            }
            bar(box.quote, frame, color, tertiary, c)
        }
    }
}
