import Foundation
import LoomCore

enum LoomRevealRow {
    enum Step: Equatable {
        case stays
        case jumps(to: CGFloat)
        case glides(to: CGFloat, from: CGFloat, near: Bool)
    }

    static func find(_ lookUp: () -> Element?, make: () -> Bool, update: () -> Void) -> Element? {
        update()
        if lookUp() == nil, make() { update() }
        guard let row = lookUp(), !row.style.hidden else { return nil }
        return row
    }

    static func descendant(_ id: String, of view: Element) -> Element? {
        for child in view.children {
            if child.style.id == id { return child }
            if let found = descendant(id, of: child) { return found }
        }
        return nil
    }

    static func step(to row: CGRect, in scroll: Element, viewport: CGRect, scale: CGFloat, shownOffset: @autoclosure () -> CGFloat?) -> Step {
        let rowY = LoomRevealRuntimePlan.revealContentOffset(rowMinY: row.minY, scrollMinY: viewport.minY, scrollOffsetY: scroll.scrollOffset.y)
        let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: scale)
        guard let target = geometry.centeredOffset(rowY: rowY, rowHeight: row.height), target != scroll.scrollOffset.y else { return .stays }
        guard let start = LoomMinimalRevealMath.animationStart(presentedOffset: shownOffset(), target: target, viewportHeight: scroll.frame.height, maxScrollOffset: scroll.maxScrollOffset) else { return .jumps(to: target) }
        return .glides(to: target, from: start.offset, near: start.near)
    }
}
