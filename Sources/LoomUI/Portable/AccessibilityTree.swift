import Foundation
import LoomCore

enum LoomAccessibilityPart: Equatable {
    case nothing
    case ownParts
    case native
    case scrollArea
    case item(LoomAccessibilityRole, holdsChildren: Bool)
    case pages
    case children
}

extension LoomAccessibilityHost {
    func accessibilityPart(of e: Element, isOffered: () -> Bool = { true }) -> LoomAccessibilityPart {
        let role = e.style.accessibilityRole
        if e.style.hidden || role == "none" { return .nothing }
        if e.kind == .segments, hasOwnParts(e) { return .ownParts }
        guard isOffered(), role != "sensitive" || readsSensitive else { return .nothing }
        if hasOwnParts(e) { return .ownParts }
        if hasNativeView(e) { return .native }
        if e.kind.isScroll, !e.isPager, role.isEmpty, e.furthestScrollOffset > 0 { return .scrollArea }
        if let spoken = accessibilityRole(for: e) { return .item(spoken, holdsChildren: LoomAccessibilityRole.exposesChildren(named: role)) }
        return runtime.hasPagers && e.isPager ? .pages : .children
    }
}

enum LoomAccessibilityReveal {
    static func scroll(to e: Element, everywhere: Bool, isAttached: () -> Bool, _ move: (Element, CGFloat) -> Void) {
        var parent = e.layoutParent
        while let ancestor = parent {
            if everywhere, !isAttached() { return }
            if ancestor.kind.isScroll {
                let frame = LoomFocusTraversal.absoluteFrame(e), viewport = LoomFocusTraversal.absoluteFrame(ancestor)
                let isStrip = ancestor.kind == .hscroll
                let distance = isStrip
                    ? distance(from: frame.minX, to: frame.maxX, into: viewport.minX, viewport.maxX)
                    : distance(from: frame.minY, to: frame.maxY, into: viewport.minY + ancestor.contentInsetTop, viewport.maxY - ancestor.contentInsetBottom)
                if let distance { move(ancestor, distance) }
                if !isStrip, !everywhere { return }
            }
            parent = ancestor.layoutParent
        }
    }

    private static func distance(from start: CGFloat, to end: CGFloat, into low: CGFloat, _ high: CGFloat) -> CGFloat? {
        if start < low { return start - low }
        return end > high ? min(end - high, start - low) : nil
    }
}
