import Foundation
import LoomCore

struct OutdatedRows {
    static let minimum = 8

    let viewport: CGFloat
    let top: CGFloat
    let margin: CGFloat
    let needsShaping: (Element) -> Bool
    let isHeld: (Element) -> Bool

    static func mayRelease(_ list: Element) -> Bool {
        guard list.touched, !list.isLazyGrid, list.children.count > minimum else { return false }
        var changed = 0
        for row in list.children where row.touched {
            changed += 1
            if changed == minimum { return true }
        }
        return false
    }

    func indices(in list: Element) -> [Int] {
        guard viewport > 0 else { return [] }
        let offsets = list.rowOffsets
        let laidOut = list.offsetsLaidOut && offsets.count == list.rowCount
        let estimate = list.rowHeightEstimate
        var anchorTop = CGFloat.infinity
        var shift: CGFloat = 0
        var far: [(index: Int, element: Element, offset: CGFloat)] = []
        for row in list.children {
            guard let index = row.locals.last?.asInt else { continue }
            let offset = laidOut && offsets.indices.contains(index) ? offsets[index] : CGFloat(index) * estimate
            if let before = Self.placed(row) {
                if before.upperBound > top, before.lowerBound < top + viewport, before.lowerBound < anchorTop {
                    anchorTop = before.lowerBound
                    shift = offset - anchorTop
                }
                if isNear(before) { continue }
            }
            if !isNear(offset...offset) {
                far.append((index, row, offset))
            }
        }
        guard far.count >= Self.minimum else { return [] }
        if shift != 0 {
            far.removeAll { row in
                let position = row.offset - shift
                return isNear(position...position)
            }
            guard far.count >= Self.minimum else { return [] }
        }
        var outdated: [Int] = []
        for row in far where Self.isPlain(row.element) && !isHeld(row.element) && hasOutdatedText(row.element) {
            outdated.append(row.index)
        }
        return outdated.count >= Self.minimum ? outdated : []
    }

    private func isNear(_ span: ClosedRange<CGFloat>) -> Bool {
        span.upperBound > top - viewport * margin && span.lowerBound < top + viewport * (1 + margin)
    }

    private func hasOutdatedText(_ element: Element) -> Bool {
        guard element.touched, !element.style.hidden else { return false }
        return element.kind == .text ? needsShaping(element) : element.children.contains(where: hasOutdatedText)
    }

    private static func placed(_ row: Element) -> ClosedRange<CGFloat>? {
        var top = CGFloat.infinity
        var bottom = -CGFloat.infinity
        for child in row.layoutChildren {
            let frame = child.frame
            guard frame.height > 0 else { continue }
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
        }
        return top < bottom ? top...bottom : nil
    }

    static func isPlain(_ element: Element) -> Bool {
        guard element.style.onAppear == nil, element.style.onDisappear == nil else { return false }
        switch element.kind {
        case .vstack, .hstack, .zstack, .grid, .wrap, .group, .conditional, .forEach, .fits, .text, .image, .svg, .spacer, .divider, .rect, .circle, .button:
            return element.children.allSatisfy(isPlain)
        default:
            return false
        }
    }
}
