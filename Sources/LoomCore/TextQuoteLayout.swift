import Foundation

public enum TextQuoteMetrics {
    public static let gap: CGFloat = 20
    public static let headerSpace: CGFloat = 20
    public static let headerBar: CGFloat = 22
    public static let headerInset: CGFloat = 8
    public static let bar: CGFloat = 3
    public static let radius: CGFloat = 3

    public static func headerBaseline(ascent: CGFloat, height: CGFloat) -> CGFloat { floor((headerBar - height) / 2) - 1 + ceil(ascent) }

    public static func icon(_ size: CGSize, in box: CGRect, hasHeader: Bool) -> CGRect {
        let inset: CGFloat = hasHeader ? 3 : 4
        return CGRect(x: box.maxX - inset - size.width, y: box.minY + (hasHeader ? (headerBar - size.height) / 2 : inset), width: size.width, height: size.height)
    }
}

public struct TextQuoteStripes {
    public static let step: CGFloat = 18
    public static let slant: CGFloat = 3

    public let isMonochrome: Bool
    public let height: CGFloat
    private let first: CGFloat

    public init(secondaryAlpha: CGFloat, hasTertiary: Bool) {
        isMonochrome = abs(secondaryAlpha - 0.2) < 0.001
        height = hasTertiary ? 6 : 9
        first = hasTertiary ? (isMonochrome ? -2 : 0) : (isMonochrome ? -4 : 5)
    }

    public func tops(in bar: CGRect, isTertiary: Bool = false) -> [CGFloat] {
        guard bar.height < 1_000_000 else { return [] }
        return stride(from: 0, to: bar.height, by: Self.step).map { bar.minY + first + $0 + (isTertiary ? height : 0) }
    }
}

public struct TextQuoteLayout<Line: LoomFlowLine> {
    public private(set) var lines: [Line] = []
    public private(set) var origins: [CGPoint] = []
    public private(set) var width: CGFloat = 0
    public private(set) var height: CGFloat = 0
    public private(set) var truncated = false
    public private(set) var boxes: [(frame: CGRect, quote: Int)] = []
    public private(set) var source: Line?

    public init<Breaker: LoomFlowBreaking>(_ breaker: Breaker, length: Int, width: CGFloat, limit: Int, quotes: [(range: NSRange, quote: LoomQuote)], headerWidths: [CGFloat?],
         lineHeight: CGFloat, spacing: CGFloat, lift: CGFloat, clips: Bool,
         fit: (Int, Line) -> (line: Line, truncated: Bool)) where Breaker.Line == Line {
        func header(_ qi: Int) -> CGFloat { quotes[qi].quote.header == nil ? 0 : TextQuoteMetrics.headerSpace }
        func minimumWidth(_ qi: Int) -> CGFloat {
            guard quotes[qi].quote.header != nil, qi < headerWidths.count else { return 0 }
            return (headerWidths[qi] ?? 0) + CGFloat(quotes[qi].quote.space) * 2 + TextQuoteMetrics.gap
        }
        func quote(at index: Int) -> Int? {
            guard length > 0 else { return nil }
            let p = min(index, length - 1)
            return quotes.firstIndex { NSLocationInRange(p, $0.range) }
        }
        func quote(in range: NSRange) -> Int? {
            quotes.lastIndex { NSIntersectionRange($0.range, range).length > 0 }
        }
        var rects: [(frame: CGRect, quote: Int)] = []
        var maxW: CGFloat = 0
        var first = true
        var previousQuote: Int?
        var start = 0
        while true {
            var breakInset: CGFloat = 0
            var offset: CGFloat = 0
            var additional: CGFloat = 0
            var quotedSpace: CGFloat?
            let currentQuote = quote(at: start)
            let opens = currentQuote != previousQuote
            let isLastAllowed = limit != Int.max && lines.count == limit - 1
            if let qi = currentQuote {
                let space = CGFloat(quotes[qi].quote.space)
                breakInset = space * 2 + TextQuoteMetrics.gap
                offset = space * 2
                additional = breakInset
                if opens {
                    height += space + spacing + (isLastAllowed && !clips ? 0 : header(qi))
                }
                quotedSpace = space
            }
            previousQuote = currentQuote
            var originY = floor(height + lineHeight - spacing * 2) + lift
            if !first { originY += spacing }
            let breakWidth = width - breakInset
            let count: Int
            if isLastAllowed && !clips && start < length && breakWidth > 0 && breakWidth.isFinite {
                count = 1
            } else {
                count = breaker.suggestedCount(at: start, width: breakWidth)
            }
            if isLastAllowed && !clips && count > 0 {
                if first { first = false } else { height += spacing }
                let original = breaker.rest(at: start)
                let fitted = fit(start, original)
                let line = fitted.line
                if fitted.truncated {
                    source = original
                    truncated = true
                }
                let lineWidth = ceil(line.flowWidth)
                height += lineHeight + spacing
                maxW = max(maxW, lineWidth + additional)
                lines.append(line)
                origins.append(CGPoint(x: offset, y: originY))
                break
            }
            guard count > 0 else {
                if !lines.isEmpty { height += spacing }
                break
            }
            if first { first = false } else { height += spacing }
            let line = breaker.line(at: start, count: count)
            let lineWidth = ceil(line.flowWidth)
            height += lineHeight
            maxW = max(maxW, lineWidth + additional)
            if let qi = quote(in: NSRange(location: start, length: count)) {
                let space = CGFloat(quotes[qi].quote.space) * 2
                let top = opens ? header(qi) : 0
                let boxWidth = max(lineWidth + max(space + TextQuoteMetrics.gap, additional), minimumWidth(qi))
                maxW = max(maxW, boxWidth)
                rects.append((CGRect(x: 0, y: originY - lineHeight - top, width: boxWidth, height: lineHeight + space + top), qi))
            }
            lines.append(line)
            origins.append(CGPoint(x: offset, y: originY))
            start += count
            if let space = quotedSpace, start >= length || quote(at: start) != currentQuote {
                height += space + space / 2
            }
            if isLastAllowed {
                truncated = start < length
                break
            }
        }
        if lines.isEmpty { height = lineHeight + spacing }
        self.width = maxW
        boxes = Self.combine(rects)
    }

    static func combine(_ rects: [(frame: CGRect, quote: Int)]) -> [(frame: CGRect, quote: Int)] {
        guard rects.count > 1 else { return rects }
        var result: [(frame: CGRect, quote: Int)] = []
        var maxW: CGFloat = 0
        for current in rects {
            if result.last?.quote == current.quote {
                let index = result.count - 1
                result[index].frame = result[index].frame.union(current.frame)
            } else {
                result.append(current)
            }
            maxW = max(maxW, current.frame.width)
        }
        return result.map { (CGRect(origin: $0.frame.origin, size: CGSize(width: maxW, height: $0.frame.height)), $0.quote) }
    }
}
