import Foundation
import LoomCore

struct LoomHostedDocument<Poses: LoomHitPoseHost> {
    let runtime: LoomRuntime
    let inHitShape: (Element, CGPoint) -> Bool

    func element(id: String) -> Element? {
        if runtime.root.style.id == id { return runtime.root }
        var found: Element?
        runtime.root.forEachDescendant { e in
            if found == nil, e.style.id == id { found = e }
        }
        return found
    }

    func frame(of element: Element) -> CGRect {
        var r = element.frame
        var p = element.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return r
    }

    func hit(_ point: CGPoint, where match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        hit(runtime.root, point, match)
    }

    func takesClick(at point: CGPoint) -> Bool {
        hit(point, where: isClickable) != nil
    }

    func click(at point: CGPoint) -> Bool {
        guard let (e, local) = hit(point, where: isClickable) else { return false }
        if runtime.hasBusy, e.isInBusySubtree { return false }
        if e.kind == .toggle {
            let flipped = Value.bool(e.style.value == 0)
            if e.style.binding != nil {
                runtime.writeBinding(e, flipped)
            } else if let change = e.style.onChange {
                runtime.perform(action: change, on: e, arguments: [flipped], directInput: true)
                return true
            }
            if let action = e.style.onTap { runtime.perform(action: action, on: e, arguments: [], directInput: true) }
            return true
        }
        guard let action = e.style.onTap else { return false }
        var arguments: [Value] = []
        if e.style.tapPoint {
            arguments = [.double(Double(local.x)), .double(Double(local.y)), .double(Double(point.x)), .double(Double(point.y)), .list([])]
        }
        runtime.perform(action: action, on: e, arguments: arguments, directInput: true)
        return true
    }

    private func isClickable(_ e: Element) -> Bool {
        if e.style.disabled { return false }
        if e.kind == .toggle { return e.style.binding != nil || e.style.onChange != nil || e.style.onTap != nil }
        return e.style.onTap != nil
    }

    private func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            for c in e.children.reversed() { if let r = hit(c, p, match) { return r } }
            return nil
        }
        var p = p
        if e.hitFlags & Poses.hitPosed != 0 {
            guard let q = Poses.unpose(e, p) else { return nil }
            p = q
        }
        let inside = e.frame.contains(p)
        guard inside || Poses.escapesFrame(e) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        let children = e.kind == .fits ? e.children.filter { e.hostsChosenAlternative($0) } : e.children
        for c in children.reversed() { if let r = hit(c, local, match) { return r } }
        return inside && inHitShape(e, own) && match(e) ? (e, own) : nil
    }
}
