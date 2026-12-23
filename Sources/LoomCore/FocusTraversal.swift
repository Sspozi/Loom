import Foundation
import LoomGeometry

public enum LoomFocusTraversal {
    public static func order(in runtime: LoomRuntime, keeping kept: Element?, isInteractive: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden { return }
            let field = e.kind == .textField || e.kind.isFieldInput
            if e === kept || !e.style.disabled && (field || isInteractive(e)) {
                out.append(e)
                if !e.style.disabled, e.kind == .button || e.style.onTap != nil { return }
            }
            if e.kind == .fits || e.isPager {
                if let chosen = selectedChild(of: e) { visit(chosen) }
            } else if e.lazyRows != nil {
                e.children.sorted { rowIndex($0) < rowIndex($1) }.forEach(visit)
            } else {
                e.children.forEach(visit)
            }
        }
        visit(runtime.root)
        return runtime.hasTabOptOuts ? out.filter { !skipsTab($0) } : out
    }

    private static func rowIndex(_ row: Element) -> Int { row.locals.last?.asInt ?? 0 }

    private static func skipsTab(_ e: Element) -> Bool {
        var current: Element? = e
        while let x = current {
            if x.style.skipsTab { return true }
            current = x.parent
        }
        return false
    }

    private static func selectedChild(of element: Element) -> Element? {
        if element.kind == .fits { return element.chosenAlternative }
        let pages = element.layoutChildren
        return pages.isEmpty ? nil : pages[element.selectedPage]
    }

    private static func includes(_ child: Element, in parent: Element) -> Bool {
        if parent.kind == .fits || parent.isPager { return selectedChild(of: parent) === child }
        return true
    }

    package static func isSelected(_ element: Element) -> Bool {
        var child = element
        while let parent = child.layoutParent {
            if !includes(child, in: parent) { return false }
            child = parent
        }
        return true
    }

    public static func isVisible(_ element: Element, in runtime: LoomRuntime, forTab: Bool) -> Bool {
        var child = element
        while !child.style.hidden {
            if forTab && child.style.skipsTab { return false }
            if child === runtime.root { return true }
            guard let parent = child.parent else { return false }
            if !child.kind.isTransparent, let container = child.layoutParent, !includes(child, in: container) { return false }
            child = parent
        }
        return false
    }

    public static func fieldId(_ e: Element) -> String? {
        var x: Element? = e
        while let c = x {
            if !c.style.id.isEmpty { return c.style.id }
            x = c.parent
        }
        return nil
    }

    public static func next(in items: [Element], after focused: Element?, forward: Bool) -> Element? {
        guard !items.isEmpty else { return nil }
        guard let index = items.firstIndex(where: { $0 === focused }) else { return forward ? items.first : items.last }
        return items[(index + (forward ? 1 : -1) + items.count) % items.count]
    }

    package static func absoluteFrame(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return r
    }

    private static func focusFrame(_ e: Element) -> CGRect {
        var frame = absoluteFrame(e)
        var child = e
        while let parent = child.parent {
            if let pin = parent.pinnedRow, pin.row === child { frame.origin.y += pin.dy }
            child = parent
        }
        return frame
    }

    package static func reveal(_ e: Element, scroll: (Element, CGFloat) -> Void) {
        var parent = e.layoutParent
        while let ancestor = parent {
            if ancestor.kind.isScroll {
                let frame = focusFrame(e)
                let viewport = focusFrame(ancestor)
                if ancestor.kind == .hscroll {
                    if frame.minX < viewport.minX { scroll(ancestor, frame.minX - viewport.minX - 8) }
                    else if frame.maxX > viewport.maxX { scroll(ancestor, frame.maxX - viewport.maxX + 8) }
                } else {
                    let top = viewport.minY + ancestor.contentInsetTop, bottom = viewport.maxY - ancestor.contentInsetBottom
                    if frame.minY < top { scroll(ancestor, frame.minY - top - 8) }
                    else if frame.maxY > bottom { scroll(ancestor, frame.maxY - bottom + 8) }
                }
            }
            parent = ancestor.layoutParent
        }
    }

    package static func ring(around e: Element, in runtime: LoomRuntime) -> (frame: CGRect, radius: CGFloat)? {
        let frame = focusFrame(e)
        var ring = frame.insetBy(dx: -3, dy: -3)
        let radius = max(4, min(e.style.cornerRadius + 3, ring.height / 2))
        var visible = LoomLazyAnchor.isAttached(e, in: runtime) && !sequence(first: e, next: { $0.parent }).contains { $0.style.hidden }
        var current = e.layoutParent
        while visible, let ancestor = current {
            if ancestor.kind.isScroll {
                let viewport = focusFrame(ancestor)
                visible = viewport.intersects(frame)
                ring = ring.intersection(viewport.insetBy(dx: -3, dy: -3))
            }
            current = ancestor.layoutParent
        }
        return visible ? (ring, radius) : nil
    }
}
