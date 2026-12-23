import Foundation
import LoomGeometry

public struct LoomGlyphCluster: Equatable {
    public let range: NSRange
    public let advance: CGFloat
    public let rightToLeft: Bool

    public init(range: NSRange, advance: CGFloat, rightToLeft: Bool = false) {
        self.range = range
        self.advance = advance
        self.rightToLeft = rightToLeft
    }
}

public protocol LoomTextShaper: AnyObject {
    func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster]
    func lineBreaks(in text: String) -> [Int]?
}

extension LoomTextShaper {
    public func lineBreaks(in text: String) -> [Int]? { nil }
}

public struct LoomClusterStyle {
    public var font: LoomFont
    public var color: LoomColor?
    public var kern: CGFloat
    public var strikethrough: Bool
    public var underline: Bool
    public var face = 0
    public var attachment: CGFloat?
    public var gap: CGFloat = 0

    public init(font: LoomFont, color: LoomColor? = nil, kern: CGFloat = 0, strikethrough: Bool = false, underline: Bool = false) {
        self.font = font
        self.color = color
        self.kern = kern
        self.strikethrough = strikethrough
        self.underline = underline
    }

    func shapes(like other: Self) -> Bool {
        font === other.font && kern == other.kern && face == other.face && attachment == nil && other.attachment == nil
    }
}

public final class LoomClusterLine: LoomLineGeometry {
    enum Direction {
        case leftToRight
        case rightToLeft
        case number
        case numberSeparator
        case numberSign
        case neutral

        var isStrong: Bool { self == .leftToRight || self == .rightToLeft }
    }

    struct Cluster {
        let range: NSRange
        let advance: CGFloat
        let direction: Direction
        let isWhitespace: Bool
        let style: LoomClusterStyle
        var isToken = false
    }

    public struct Glyphs {
        public let range: NSRange
        public let x: CGFloat
        public let advance: CGFloat
        public let isRightToLeft: Bool
        public let isToken: Bool
        public let style: LoomClusterStyle

        var leadingEdge: CGFloat { isRightToLeft ? x + advance : x }
        var trailingEdge: CGFloat { isRightToLeft ? x : x + advance }
    }

    public let characterRange: NSRange
    public let metrics: LoomLineMetrics
    public let glyphs: [Glyphs]
    public let cut: Range<Int>?
    let clusters: [Cluster]
    private let logical: [Int]
    private let isRightToLeft: Bool

    convenience init(_ clusters: [Cluster], range: NSRange, isRightToLeft: Bool, cut: Range<Int>? = nil) {
        self.init(clusters, range: range, isRightToLeft: isRightToLeft, cut: cut, measuring: false)
    }

    fileprivate init(_ clusters: [Cluster], range: NSRange, isRightToLeft: Bool, cut: Range<Int>?, measuring: Bool) {
        self.clusters = clusters
        self.isRightToLeft = isRightToLeft
        self.cut = cut
        characterRange = range
        var simple = !isRightToLeft
        var fonts: [LoomFont] = []
        for index in clusters.indices {
            if simple && clusters[index].direction == .rightToLeft { simple = false }
            let font = clusters[index].style.font
            if fonts.last !== font { fonts.append(font) }
        }
        let levels: [Int] = simple ? [] : Self.levels(clusters, isRightToLeft: isRightToLeft)
        let order: [Int] = simple ? [] : Self.visualOrder(levels)
        let trailing = clusters.reversed().prefix { $0.isWhitespace }.reduce(0) { $0 + $1.advance }
        let start = isRightToLeft ? -trailing : 0
        var x = start
        let placementCount = measuring && simple ? 0 : clusters.count
        if placementCount == 0 {
            for index in clusters.indices { x += clusters[index].advance }
        }
        var placed: [Glyphs] = []
        var positions = [Int](repeating: -1, count: placementCount)
        var hasToken = false
        placed.reserveCapacity(placementCount)
        for position in 0..<placementCount {
            let index = simple ? position : order[position]
            let cluster = clusters[index]
            let rtl = !simple && levels[index] % 2 == 1
            placed.append(Glyphs(range: cluster.range, x: x, advance: cluster.advance, isRightToLeft: rtl,
                                 isToken: cluster.isToken, style: cluster.style))
            if cluster.isToken {
                hasToken = true
            } else {
                positions[index] = position
            }
            x += cluster.advance
        }
        glyphs = placed
        if hasToken { positions.removeAll { $0 < 0 } }
        logical = positions
        metrics = LoomLineMetrics(width: x - start, trailingWhitespace: trailing, ascent: fonts.lazy.map(\.ascender).max() ?? 0,
                                  descent: fonts.lazy.map { -$0.descender }.max() ?? 0, leading: fonts.lazy.map(\.leading).max() ?? 0)
    }

    public var startsRightToLeft: Bool { glyphs.first?.isRightToLeft ?? false }
    public var containsRightToLeft: Bool { glyphs.contains(where: \.isRightToLeft) }
    public var mixesDirections: Bool {
        guard let first = glyphs.first?.isRightToLeft else { return false }
        return glyphs.contains { $0.isRightToLeft != first }
    }

    public var runsLeftToRight: Bool { !containsRightToLeft }
    public var glyphCount: Int { glyphs.count }

    public var directionRuns: [LoomLineRun] {
        var result: [LoomLineRun] = []
        for glyph in glyphs {
            let extent = LoomLineExtent(minX: glyph.x, maxX: glyph.x + glyph.advance)
            if let last = result.last, last.isRightToLeft == glyph.isRightToLeft, last.isToken == glyph.isToken,
               NSMaxRange(last.range) == glyph.range.location || NSMaxRange(glyph.range) == last.range.location {
                result[result.count - 1] = LoomLineRun(range: NSUnionRange(last.range, glyph.range), extent: last.extent?.union(extent) ?? extent,
                                                       isRightToLeft: last.isRightToLeft, isToken: last.isToken)
            } else {
                result.append(LoomLineRun(range: glyph.range, extent: extent, isRightToLeft: glyph.isRightToLeft, isToken: glyph.isToken))
            }
        }
        return result
    }

    public var contextColorStart: Int? { glyphs.first { $0.style.color == nil }?.range.location }

    public func caret(at index: Int) -> LoomLineCaret {
        guard let first = logical.first, let last = logical.last else { return LoomLineCaret(primary: 0, secondary: 0) }
        if index <= characterRange.location {
            let edge = glyphs[first].range.location == characterRange.location ? glyphs[first].leadingEdge : 0
            return LoomLineCaret(primary: edge, secondary: edge)
        }
        if index >= NSMaxRange(glyphs[last].range) {
            let edge = index == NSMaxRange(glyphs[last].range) || index >= NSMaxRange(characterRange) && NSMaxRange(glyphs[last].range) == NSMaxRange(characterRange)
                ? glyphs[last].trailingEdge : 0
            return LoomLineCaret(primary: edge, secondary: edge)
        }
        let position = logical.orderedFirstIndex { NSMaxRange(glyphs[$0].range) > index }
        let glyph = glyphs[logical[position]]
        guard glyph.range.location <= index else { return LoomLineCaret(primary: 0, secondary: 0) }
        let isBoundary = glyph.range.location == index && position > 0
        return LoomLineCaret(primary: glyph.leadingEdge, secondary: isBoundary ? glyphs[logical[position - 1]].trailingEdge : glyph.leadingEdge)
    }

    public func character(at point: CGPoint) -> Int {
        let visible = glyphs.filter { !$0.isToken }
        guard let hit = visible.first(where: { point.x < $0.x + $0.advance }) ?? visible.last else { return characterRange.location }
        let isAfter = (point.x >= hit.x + hit.advance / 2) != hit.isRightToLeft
        return isAfter ? NSMaxRange(hit.range) : hit.range.location
    }

    public func pen(flush: CGFloat, width: CGFloat) -> CGFloat {
        max(0, (width - metrics.inkWidth) * flush)
    }

    public func glyphExtent(of range: NSRange) -> LoomLineExtent? {
        glyphs.lazy.filter { !$0.isToken && NSLocationInRange($0.range.location, range) }
            .map { LoomLineExtent(minX: $0.x, maxX: $0.x + $0.advance) }
            .reduce(nil) { $0?.union($1) ?? $1 }
    }

    public func glyphExtents(of ranges: [NSRange]) -> [LoomLineExtent?] { ranges.map { glyphExtent(of: $0) } }

    public func clusters(in text: NSString) -> [LoomLineCluster] {
        glyphs.filter { !$0.isToken }.map { LoomLineCluster(location: $0.range.location, extent: LoomLineExtent(minX: $0.x, maxX: $0.x + $0.advance)) }
    }

    func truncated(maxWidth: CGFloat, reserve: CGFloat, truncation: LoomTextTruncation, token: () -> LoomClusterLine) -> (line: LoomClusterLine, truncated: Bool) {
        guard metrics.inkWidth >= maxWidth else { return (self, false) }
        return (cut(to: maxWidth - reserve, truncation: truncation, mark: token()), true)
    }

    func cut(to width: CGFloat, truncation: LoomTextTruncation, mark: LoomClusterLine) -> LoomClusterLine {
        cut(to: width, truncation: truncation, mark: mark, measuring: false)
    }

    fileprivate func cut(to width: CGFloat, truncation: LoomTextTruncation, mark: LoomClusterLine, measuring: Bool) -> LoomClusterLine {
        let token = mark.clusters.map { cluster -> Cluster in
            var cluster = cluster
            cluster.isToken = true
            return cluster
        }
        let room = width - mark.metrics.width
        let share = truncation == .middle ? room / 2 : room
        var head = clusters.prefix(truncation == .start ? 0 : Self.count(clusters, fitting: share))
        if truncation == .end { head = head.dropLast(head.reversed().prefix { $0.isWhitespace }.count) }
        let tail = clusters.dropFirst(head.count).suffix(truncation == .end ? 0 : Self.count(clusters.reversed(), fitting: share)).drop { truncation == .start && $0.isWhitespace }
        let start = head.last.map { NSMaxRange($0.range) } ?? characterRange.location
        let end = max(start, tail.first?.range.location ?? NSMaxRange(characterRange))
        return LoomClusterLine(head + token + tail, range: characterRange, isRightToLeft: isRightToLeft, cut: start..<end, measuring: measuring)
    }

    static func isRightToLeft(_ clusters: [Cluster]) -> Bool {
        clusters.first { $0.direction.isStrong }?.direction == .rightToLeft
    }

    private static func count(_ clusters: [Cluster], fitting width: CGFloat) -> Int {
        var left = width
        return clusters.prefix { cluster in
            left -= cluster.advance
            return left >= 0
        }.count
    }

    private static func levels(_ clusters: [Cluster], isRightToLeft: Bool) -> [Int] {
        let base = isRightToLeft ? 1 : 0
        let end = clusters.count - clusters.reversed().prefix { $0.isWhitespace }.count
        let directions = resolvedDirections(clusters, isRightToLeft: isRightToLeft)
        func side(_ direction: Direction) -> Int { direction == .leftToRight ? base * 2 : 1 }
        var levels = [Int](repeating: base, count: clusters.count)
        var index = 0
        var previous = base
        while index < end {
            if directions[index] != .neutral {
                previous = side(directions[index])
                levels[index] = directions[index] == .number ? 2 : previous
                index += 1
                continue
            }
            let next = directions[index..<end].firstIndex { $0 != .neutral } ?? end
            let following = next < end ? side(directions[next]) : base
            for neutral in index..<next { levels[neutral] = previous == following ? previous : base }
            index = next
        }
        return levels
    }

    private static func resolvedDirections(_ clusters: [Cluster], isRightToLeft: Bool) -> [Direction] {
        var directions = clusters.map(\.direction)
        for index in directions.indices where directions[index] == .numberSeparator {
            let joinsNumbers = index > 0 && directions[index - 1] == .number && index + 1 < directions.count && directions[index + 1] == .number
            directions[index] = joinsNumbers ? .number : .neutral
        }
        var index = 0
        while index < directions.count {
            let end = directions[index...].firstIndex { $0 != .numberSign } ?? directions.count
            guard end > index else { index += 1; continue }
            let touchesNumber = index > 0 && directions[index - 1] == .number || end < directions.count && directions[end] == .number
            for sign in index..<end { directions[sign] = touchesNumber ? .number : .neutral }
            index = end
        }
        var strong = isRightToLeft ? Direction.rightToLeft : .leftToRight
        for index in directions.indices {
            if directions[index].isStrong { strong = directions[index] }
            if directions[index] == .number, strong == .leftToRight { directions[index] = .leftToRight }
        }
        return directions
    }

    private static func visualOrder(_ levels: [Int]) -> [Int] {
        var order = Array(levels.indices)
        guard let highest = levels.max(), highest > 0 else { return order }
        for level in stride(from: highest, through: 1, by: -1) {
            var start = 0
            while start < order.count {
                guard levels[order[start]] >= level else { start += 1; continue }
                let end = order[start...].firstIndex { levels[$0] < level } ?? order.count
                order[start..<end].reverse()
                start = end
            }
        }
        return order
    }
}

public struct LoomClusterBreaker {
    private let clusters: [LoomClusterLine.Cluster]
    private let text: LoomClusterText
    private let source: NSString
    private let breaks: [Bool]
    private let isHardBreak: [Bool]
    private let paragraphs: [(end: Int, isRightToLeft: Bool)]
    private var measuring = false
    public let length: Int

    public struct Measurer: LoomFlowBreaking {
        public struct Line: LoomFlowLine {
            public let characterRange: NSRange
            public let metrics: LoomLineMetrics
            public let cut: Range<Int>?
            public let flowsRightToLeft: Bool
            public var flowWidth: CGFloat { metrics.inkWidth }

            fileprivate init(_ line: LoomClusterLine) {
                characterRange = line.characterRange
                metrics = line.metrics
                cut = line.cut
                flowsRightToLeft = line.containsRightToLeft
            }
        }

        private let breaker: LoomClusterBreaker

        public init(_ source: LoomClusterBreaker) {
            var copy = source
            copy.measuring = true
            breaker = copy
        }

        public var length: Int { breaker.length }

        public func suggestedCount(at start: Int, width: CGFloat) -> Int {
            breaker.suggestedCount(at: start, width: width)
        }

        public func count(at start: Int, width: CGFloat) -> Int {
            breaker.count(at: start, width: width)
        }

        public func line(at start: Int, count: Int) -> Line {
            Line(breaker.line(at: start, count: count, offset: nil))
        }

        public func rest(at start: Int) -> Line {
            Line(breaker.rest(at: start, offset: nil))
        }

        public func lastLine(at start: Int, count: Int, width: CGFloat, truncation: LoomTextTruncation,
                             token: () -> LoomClusterLine) -> (line: Line, source: Line, isCut: Bool) {
            let result = breaker.lastLine(at: start, count: count, width: width, truncation: truncation, token: token)
            return (Line(result.line), Line(result.source), result.line !== result.source)
        }
    }

    fileprivate init(_ text: LoomClusterText, lineBreaks: [Int]?) {
        self.text = text
        let source = text.string as NSString
        self.source = source
        let units = Array(text.string.utf16)
        let clusters = text.clusters(in: NSRange(location: 0, length: source.length), source: source, units: units)
        self.clusters = clusters
        length = source.length
        let scalars = lineBreaks == nil ? clusters.map { Self.scalar(in: units, at: NSMaxRange($0.range) - 1) } : []
        let isHardBreak = lineBreaks == nil ? scalars.map(Self.isHardBreak) : clusters.map {
            Self.isHardBreak(UInt32(units[NSMaxRange($0.range) - 1]))
        }
        var paragraphs: [(end: Int, isRightToLeft: Bool)] = []
        var direction = LoomClusterLine.Direction.neutral
        for index in clusters.indices {
            if !direction.isStrong { direction = clusters[index].direction }
            if isHardBreak[index] || index == clusters.count - 1 {
                paragraphs.append((index + 1, direction == .rightToLeft))
                direction = .neutral
            }
        }
        self.isHardBreak = isHardBreak
        self.paragraphs = paragraphs
        if let lineBreaks {
            var next = 0
            breaks = clusters.map { cluster in
                let end = NSMaxRange(cluster.range)
                while next < lineBreaks.count, lineBreaks[next] < end { next += 1 }
                return next < lineBreaks.count && lineBreaks[next] == end
            }
            return
        }
        breaks = scalars.indices.map { index in
            if clusters[index].isWhitespace { return ![0xA0, 0x2007, 0x202F].contains(scalars[index]) }
            if scalars[index] == 0x2D, index + 1 < scalars.count, (0x30...0x39).contains(scalars[index + 1]) { return false }
            if [0x2D, 0xAD, 0x200B, 0x2010, 0x2013, 0x2014].contains(scalars[index]) { return true }
            guard index + 1 < scalars.count else { return Self.isIdeograph(scalars[index]) }
            let next = scalars[index + 1]
            return (Self.isIdeograph(scalars[index]) || Self.isIdeograph(next)) && !Self.staysWithNext(scalars[index]) && !Self.staysWithPrevious(next)
        }
    }

    public func suggestedCount(at start: Int, width: CGFloat) -> Int {
        guard width > 0, start < length else { return 0 }
        let first = index(at: start)
        var used: CGFloat = 0
        var lastBreak = first
        var end = clusters.count
        for index in first..<clusters.count {
            if isHardBreak[index] { end = index + 1; break }
            used += clusters[index].advance
            if used > width, !clusters[index].isWhitespace {
                end = lastBreak > first ? lastBreak : max(index, first + 1)
                break
            }
            if breaks[index] { lastBreak = index + 1 }
        }
        guard end > first else { return length - start }
        func count() -> Int { NSMaxRange(clusters[end - 1].range) - start }
        while end > first + 1, splitsRun(at: first) || splitsRun(at: end) {
            if line(at: start, count: count()).metrics.inkWidth <= width { break }
            end = breaks[first..<(end - 1)].lastIndex(of: true).map { $0 + 1 } ?? end - 1
        }
        return count()
    }

    private func splitsRun(at index: Int) -> Bool {
        guard index > 0, index < clusters.count, !breaks[index - 1] else { return false }
        let before = clusters[index - 1], after = clusters[index]
        return !before.isWhitespace && !after.isWhitespace && before.style.shapes(like: after.style)
    }

    public func clusterEnd(at start: Int, width: CGFloat) -> Int {
        guard start < length, let last = clusters.last, start < NSMaxRange(last.range) else { return start }
        let first = index(at: start)
        var used: CGFloat = 0
        var end = first
        while end < clusters.count, !isHardBreak[end] {
            used += clusters[end].advance
            if used > width { break }
            end += 1
        }
        return max(start + 1, NSMaxRange(clusters[max(first, end - 1)].range)) - 1
    }

    public func line(at start: Int, count: Int, offset: Double? = nil) -> LoomClusterLine {
        let range = NSRange(location: start, length: max(0, min(count, length - start)))
        let first = index(at: start), end = index(at: NSMaxRange(range))
        let part = splitsRun(at: first) || splitsRun(at: end) ? text.clusters(in: range, source: source)
            : first == 0 && end == clusters.count ? clusters : Array(clusters[first..<end])
        return LoomClusterLine(part, range: range, isRightToLeft: isRightToLeft(atCluster: first), cut: nil, measuring: measuring)
    }

    public func rest(at start: Int, offset: Double? = nil) -> LoomClusterLine {
        line(at: start, count: length - start, offset: offset)
    }

    private func index(at location: Int) -> Int {
        clusters.orderedFirstIndex { NSMaxRange($0.range) > location }
    }

    private func isRightToLeft(atCluster cluster: Int) -> Bool {
        let paragraph = paragraphs.orderedFirstIndex { $0.end > cluster }
        return paragraph < paragraphs.count && paragraphs[paragraph].isRightToLeft
    }

    public func lastLine(at start: Int, count: Int, width: CGFloat, truncation: LoomTextTruncation, token: () -> LoomClusterLine) -> (line: LoomClusterLine, source: LoomClusterLine) {
        let source = rest(at: start)
        let first = index(at: start)
        let end = first < clusters.count ? isHardBreak[first...].firstIndex(of: true) : nil
        if truncation == .end, let end, NSMaxRange(clusters[end].range) < length {
            let paragraph = line(at: start, count: clusters[end].range.location - start), mark = token()
            return (paragraph.cut(to: min(width, ceil(paragraph.metrics.width + mark.metrics.width)), truncation: .end, mark: mark, measuring: measuring), source)
        }
        guard source.metrics.inkWidth >= width else { return (source, source) }
        let mark = token()
        return (mark.metrics.width > width ? line(at: start, count: count) : source.cut(to: width, truncation: truncation, mark: mark, measuring: measuring), source)
    }

    private static func isHardBreak(_ scalar: UInt32) -> Bool {
        (0x0A...0x0D).contains(scalar) || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029
    }

    private static func scalar(in units: [UInt16], at index: Int) -> UInt32 {
        let unit = UInt32(units[index])
        guard unit & 0xFC00 == 0xDC00, index > 0 else { return unit }
        let lead = UInt32(units[index - 1])
        return lead & 0xFC00 == 0xD800 ? 0x10000 + (lead & 0x3FF) << 10 + unit & 0x3FF : unit
    }

    private static func staysWithNext(_ scalar: UInt32) -> Bool {
        if joiners.contains(scalar) { return true }
        let category = Unicode.Scalar(scalar)?.properties.generalCategory
        return category == .openPunctuation || category == .initialPunctuation
    }

    private static func staysWithPrevious(_ scalar: UInt32) -> Bool {
        if joiners.contains(scalar) || nonstarters.contains(scalar) { return true }
        let category = Unicode.Scalar(scalar)?.properties.generalCategory
        return category == .closePunctuation || category == .finalPunctuation
    }

    private static let joiners: Set<UInt32> = [0xA0, 0x202F, 0x2060, 0xFEFF]
    private static let nonstarters: Set<UInt32> = [
        0x21, 0x2C, 0x2E, 0x3A, 0x3B, 0x3F, 0x2025, 0x2026, 0x3001, 0x3002, 0x3005, 0x309D, 0x309E, 0x30FB, 0x30FD, 0x30FE,
        0xFF01, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0xFF1F,
    ]

    private static func isIdeograph(_ scalar: UInt32) -> Bool {
        (0x3040...0x30FF).contains(scalar) || (0x3400...0x4DBF).contains(scalar) || (0x4E00...0x9FFF).contains(scalar)
            || (0xF900...0xFAFF).contains(scalar) || (0x20000...0x3FFFF).contains(scalar)
    }
}

public struct LoomClusterText {
    public struct Run {
        public let text: String
        public let style: LoomClusterStyle

        public init(_ text: String, style: LoomClusterStyle) {
            self.text = text
            self.style = style
        }
    }

    public let string: String
    public let length: Int
    private let runs: [(range: NSRange, style: LoomClusterStyle)]
    private let shaper: LoomTextShaper

    public init(_ runs: [Run], shaper: LoomTextShaper) {
        self.shaper = shaper
        string = runs.count == 1 ? runs[0].text : runs.map(\.text).joined()
        var location = 0
        self.runs = runs.compactMap { run in
            let range = NSRange(location: location, length: run.text.utf16.count)
            location += range.length
            return range.length > 0 ? (range, run.style) : nil
        }
        length = location
    }

    public var firstFont: LoomFont? { runs.first?.style.font }

    public func breaker() -> LoomClusterBreaker {
        LoomClusterBreaker(self, lineBreaks: shaper.lineBreaks(in: string))
    }

    fileprivate func clusters(in selection: NSRange, source: NSString, units supplied: [UInt16]? = nil) -> [LoomClusterLine.Cluster] {
        let selected = selection.length == length ? string : source.substring(with: selection)
        let units = supplied ?? Array(selected.utf16)
        var clusters: [LoomClusterLine.Cluster] = []
        clusters.reserveCapacity(selection.length)
        func append(_ range: NSRange, advance: CGFloat, isRightToLeft: Bool, style: LoomClusterStyle) {
            let start = range.location - selection.location
            let kind = Self.kind(units[start..<(start + range.length)], isRightToLeft: isRightToLeft)
            clusters.append(.init(range: range, advance: advance, direction: kind.direction, isWhitespace: kind.isWhitespace, style: style))
        }
        var first = selection.location == 0 ? 0 : runs.orderedFirstIndex { NSMaxRange($0.range) > selection.location }
        while first < runs.count, runs[first].range.location < NSMaxRange(selection) {
            let style = runs[first].style
            var last = first
            if let width = style.attachment {
                append(NSIntersectionRange(selection, runs[first].range), advance: width + style.gap, isRightToLeft: false, style: style)
                first += 1
                continue
            }
            while last + 1 < runs.count, runs[last + 1].range.location < NSMaxRange(selection), runs[last + 1].style.shapes(like: style) { last += 1 }
            let range = NSIntersectionRange(selection, NSUnionRange(runs[first].range, runs[last].range))
            for cluster in shaper.clusters(of: range == selection ? selected : source.substring(with: range), style: style) {
                let location = range.location + cluster.range.location
                while first < last, NSMaxRange(runs[first].range) <= location { first += 1 }
                let part = NSRange(location: location, length: cluster.range.length), run = runs[first]
                let gap = NSMaxRange(part) >= NSMaxRange(run.range) ? run.style.gap : 0
                append(part, advance: cluster.advance + gap, isRightToLeft: cluster.rightToLeft, style: run.style)
            }
            first = last + 1
        }
        return clusters
    }

    private static func kind(_ units: ArraySlice<UInt16>, isRightToLeft: Bool) -> (isWhitespace: Bool, direction: LoomClusterLine.Direction) {
        let strong = isRightToLeft ? LoomClusterLine.Direction.rightToLeft : .leftToRight
        if units.count == 1, let unit = units.first {
            if unit < 0x80 {
                switch unit {
                case 0x20, 0x09...0x0D: return (true, .neutral)
                case 0x30...0x39: return (false, .number)
                case 0x41...0x5A, 0x61...0x7A: return (false, strong)
                case 0x2B...0x2F, 0x3A: return (false, .numberSeparator)
                case 0x23...0x25: return (false, .numberSign)
                default: return (false, .neutral)
                }
            }
            if let scalar = Unicode.Scalar(UInt32(unit)) {
                let properties = scalar.properties
                let isWhitespace = properties.isWhitespace
                if properties.isAlphabetic { return (isWhitespace, strong) }
                if properties.numericType != nil { return (isWhitespace, .number) }
                if unit == 0xA0 { return (isWhitespace, .numberSeparator) }
                let isSign = unit == 0xB0 || properties.generalCategory == .currencySymbol
                return (isWhitespace, isSign ? .numberSign : .neutral)
            }
        }
        let scalars = String(decoding: units, as: UTF16.self).unicodeScalars
        let isWhitespace = scalars.allSatisfy(\.properties.isWhitespace)
        if scalars.contains(where: \.properties.isAlphabetic) { return (isWhitespace, strong) }
        if scalars.contains(where: { $0.properties.numericType != nil }) { return (isWhitespace, .number) }
        if units.count == 1, units.first == 0xA0 { return (isWhitespace, .numberSeparator) }
        let isSign = units.count == 1 && units.first == 0xB0 || scalars.first?.properties.generalCategory == .currencySymbol
        return (isWhitespace, isSign ? .numberSign : .neutral)
    }

    public func mark(_ text: String, font: LoomFont, color: LoomColor) -> LoomClusterLine {
        LoomClusterText([Run(text, style: LoomClusterStyle(font: font, color: color))], shaper: shaper).breaker().rest(at: 0)
    }

    public func style(at location: Int, effectiveRange: inout NSRange) -> LoomClusterStyle? {
        guard let run = runs.first(where: { NSLocationInRange(location, $0.range) }) else { return nil }
        effectiveRange = run.range
        return run.style
    }

    public func forEachStyle(in range: NSRange, _ body: (NSRange, LoomClusterStyle) -> Void) {
        for run in runs {
            let part = NSIntersectionRange(run.range, range)
            if part.length > 0 { body(part, run.style) }
        }
    }
}

#if !(canImport(AppKit) && canImport(CoreText))
public typealias LoomShapedLine = LoomClusterLine
public typealias LoomLineTruncation = LoomTextTruncation

extension LoomClusterBreaker: LoomLineBreaking {
    public func truncated(_ line: LoomClusterLine, maxWidth: CGFloat, reserve: CGFloat, truncation: LoomTextTruncation,
                          token: () -> LoomClusterLine) -> (line: LoomClusterLine, truncated: Bool) {
        line.truncated(maxWidth: maxWidth, reserve: reserve, truncation: truncation, token: token)
    }
}

extension LoomClusterText: LoomParagraphText {
    public func lineBreaker(offset: Double) -> LoomLineBreaking { breaker() }
    public func ellipsis(font: LoomFont, color: LoomColor) -> LoomClusterLine { mark("…", font: font, color: color) }

    public func foregroundColor(at location: Int, effectiveRange: inout NSRange) -> LoomColor? {
        style(at: location, effectiveRange: &effectiveRange)?.color
    }

    public func forEachDecorationRun(in range: NSRange, _ body: (NSRange, LoomDecorationRun) -> Void) {
        forEachStyle(in: range) { range, style in
            body(range, LoomDecorationRun(font: style.font, color: style.color, strikethrough: style.strikethrough, underline: style.underline))
        }
    }
}
#endif
