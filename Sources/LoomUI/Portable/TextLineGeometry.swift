import Foundation
import LoomCore

struct TextLineGeometry<Line: LoomLineGeometry> {
    let lines: [Line]
    let origins: [CGPoint]
    let lineHeight: CGFloat
    let string: NSString
    var skipsTokens = false

    func frame(ofLine i: Int) -> CGRect {
        CGRect(x: origins[i].x, y: origins[i].y, width: ceil(lines[i].metrics.inkWidth), height: lineHeight)
    }

    func line(near location: CGPoint) -> Int {
        guard !lines.isEmpty else { return -1 }
        if location.y == .greatestFiniteMagnitude { return lines.count - 1 }
        if location.y == 0 { return 0 }
        var closest = 0
        var closestDistance = CGFloat.greatestFiniteMagnitude
        for i in lines.indices {
            let band = CGRect(origin: origins[i], size: CGSize(width: 0, height: lineHeight))
            let p = CGPoint(x: location.x, y: location.y + 5 + band.height / 2)
            if p.y >= band.minY, p.y <= band.maxY, frame(ofLine: i).contains(p) { return i }
            let d = abs(p.y - band.midY)
            if d < closestDistance {
                closestDistance = d
                closest = i
            }
        }
        return closest
    }

    func isOutsideText(_ point: CGPoint, line i: Int, constrainsLeadingEdge: ((Int) -> Bool)? = nil) -> Bool {
        point.x > origins[i].x + frame(ofLine: i).width || isBeforeLeadingEdge(point, line: i, constrainsLeadingEdge)
    }

    private func isBeforeLeadingEdge(_ point: CGPoint, line: Int, _ constrains: ((Int) -> Bool)?) -> Bool {
        guard let constrains, point.x < floor(origins[line].x) else { return false }
        return constrains(line)
    }

    func character(at point: CGPoint, constrainsLeadingEdge: ((Int) -> Bool)? = nil, underPoint: Bool = false, allowsEnd: Bool = false) -> Int {
        let i = line(near: point)
        guard i != -1 else { return -1 }
        let line = lines[i]
        let x = point.x - origins[i].x
        guard line.metrics.width > x, !isBeforeLeadingEdge(point, line: i, constrainsLeadingEdge) else { return -1 }
        let index = underPoint ? character(under: x, in: line) : line.character(at: CGPoint(x: x, y: 0))
        return index == string.length && !allowsEnd ? index - 1 : index
    }

    private func character(under x: CGFloat, in line: Line) -> Int {
        let index = line.character(at: CGPoint(x: x, y: 0))
        guard index > 0, index <= string.length else { return index }
        let previous = string.rangeOfComposedCharacterSequence(at: index - 1).location
        let start = line.caret(at: previous).primary
        let end = line.caret(at: index).secondary
        return x >= min(start, end) && x < max(start, end) ? previous : index
    }

    func selectedRange(start: CGPoint, current: CGPoint, dragX: ((Int) -> CGFloat)? = nil, word: ((Int) -> NSRange)? = nil) -> NSRange {
        var selected = NSRange(location: NSNotFound, length: 0)
        guard !lines.isEmpty else { return selected }
        let anchor = (line: line(near: start), point: start)
        let cursor = (line: line(near: current), point: current)
        if let word, string.length > 0 {
            let words = [anchor, cursor].map { end -> NSRange in
                let range = lines[end.line].characterRange
                let index = character(under: end.point.x - (dragX?(end.line) ?? origins[end.line].x), in: lines[end.line])
                return word(min(max(range.location, min(index, NSMaxRange(range) - 1)), string.length - 1))
            }
            return NSUnionRange(words[0], words[1])
        }
        let reversed = cursor.line < anchor.line
        let first = reversed ? cursor : anchor
        let last = reversed ? anchor : cursor
        for i in stride(from: anchor.line, through: cursor.line, by: reversed ? -1 : 1) {
            let line = lines[i]
            let range = line.characterRange
            let dx = dragX?(i) ?? origins[i].x
            var startIndex = range.location
            var endIndex = NSMaxRange(range)
            if i == first.line { startIndex = line.character(at: CGPoint(x: first.point.x - dx, y: first.point.y)) }
            if i == last.line { endIndex = line.character(at: CGPoint(x: last.point.x - dx, y: last.point.y)) }
            if startIndex > endIndex { swap(&startIndex, &endIndex) }
            if endIndex - startIndex > 0 && (selected.location == NSNotFound || selected.location > startIndex) {
                selected.location = startIndex
            }
            selected.length += endIndex - startIndex
        }
        return selected
    }

    func selectionRects(_ selection: NSRange, maxY: CGFloat? = nil, overTiles: Bool = false, stopsAfterSelection: Bool = true,
                        paintX: ((Int, CGPoint) -> CGFloat)? = nil) -> [CGRect] {
        guard selection.location != NSNotFound, selection.length > 0 else { return [] }
        var rects: [CGRect] = []
        for i in lines.indices {
            let line = lines[i]
            let range = line.characterRange
            if stopsAfterSelection, range.location >= NSMaxRange(selection) { break }
            let part = NSIntersectionRange(range, selection)
            guard part.length > 0 else { continue }
            if let maxY, origins[i].y - lineHeight >= maxY { continue }
            let metrics = line.metrics
            func append(_ start: CGFloat, _ end: CGFloat) {
                let y = origins[i].y - lineHeight + (overTiles ? 2 : lineHeight * 0.12)
                var rect = CGRect(x: origins[i].x + start, y: y, width: end - start, height: lineHeight + ceil(metrics.descent - metrics.leading))
                if overTiles {
                    rect = rect.standardized
                } else if let paintX {
                    rect.origin.x = paintX(i, rect.origin)
                }
                rects.append(rect)
            }
            let spans = line.splitSpans(part, skipsTokens: skipsTokens)
            if !spans.isEmpty {
                for span in spans { append(span.lowerBound, span.upperBound) }
                continue
            }
            let end = NSMaxRange(part)
            var endOffset = line.caret(at: end).primary
            if !overTiles, endOffset == 0, !reachesRightToLeftEnd(line, range: range, end: end) {
                var index = end - 1
                let lower = max(1, range.location)
                while endOffset == 0 && index >= lower {
                    endOffset = line.caret(at: index).primary
                    index -= 1
                }
            }
            append(line.caret(at: part.location).primary, endOffset)
        }
        return rects
    }

    private func reachesRightToLeftEnd(_ line: Line, range: NSRange, end: Int) -> Bool {
        var last = min(NSMaxRange(range), string.length) - 1
        while last >= range.location, let scalar = Unicode.Scalar(string.character(at: last)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            last -= 1
        }
        guard last >= range.location, last < end else { return false }
        return line.directionRuns.contains { $0.isRightToLeft && NSLocationInRange(last, $0.range) }
    }
}

extension LoomLineGeometry {
    func splitSpans(_ selection: NSRange, skipsTokens: Bool = false) -> [ClosedRange<CGFloat>] {
        guard mixesDirections else { return [] }
        let spans = runSpans(selection, skipsTokens: skipsTokens)
        guard spans.count == 1 else { return spans }
        let start = caret(at: selection.location).primary
        let end = caret(at: NSMaxRange(selection)).primary
        return end != 0 && spans[0].upperBound - spans[0].lowerBound > abs(end - start) + 0.5 ? spans : []
    }

    func visualSpans(_ range: NSRange, skipsTokens: Bool = false) -> [ClosedRange<CGFloat>] {
        if mixesDirections {
            let spans = runSpans(range, skipsTokens: skipsTokens)
            if !spans.isEmpty { return spans }
        }
        let start = caret(at: range.location).primary
        let end = caret(at: NSMaxRange(range)).primary
        return [min(start, end)...max(start, end)]
    }

    func runSpans(_ selection: NSRange, skipsTokens: Bool = false, in runs: [LoomLineRun]? = nil) -> [ClosedRange<CGFloat>] {
        var spans: [ClosedRange<CGFloat>] = []
        for run in runs ?? directionRuns {
            let part = NSIntersectionRange(selection, run.range)
            guard part.length > 0, let extent = run.extent, !(skipsTokens && run.isToken) else { continue }
            let leading = run.isRightToLeft ? extent.maxX : extent.minX
            let trailing = run.isRightToLeft ? extent.minX : extent.maxX
            let start = part.location == run.range.location ? leading : caret(at: part.location).primary
            let end = NSMaxRange(part) == NSMaxRange(run.range) ? trailing : caret(at: NSMaxRange(part)).primary
            if start != end { spans.append(min(start, end)...max(start, end)) }
        }
        guard spans.count > 1 else { return spans }
        spans.sort { $0.lowerBound < $1.lowerBound }
        var last = 0
        for i in 1..<spans.count {
            let span = spans[i], previous = spans[last]
            if span.lowerBound <= previous.upperBound + 0.5 {
                spans[last] = previous.lowerBound...max(previous.upperBound, span.upperBound)
            } else {
                last += 1
                spans[last] = span
            }
        }
        spans.removeLast(spans.count - last - 1)
        return spans
    }
}
