import LoomCore
import LoomGeometry

extension Area {
    func joined(_ o: Area) -> Area {
        Area(left: min(left, o.left), top: min(top, o.top), right: max(right, o.right), bottom: max(bottom, o.bottom))
    }

    func misses(_ p: CGPoint, by margin: Double) -> Bool {
        let x = p.x.native, y = p.y.native
        return x < left - margin || y < top - margin || x > right + margin || y > bottom + margin
    }
}

extension Painter {
    private static let reachMargin = 0.01

    func childrenReach(_ p: CGPoint, in e: Element, _ look: Look) -> Bool {
        !swipes.isEmpty || !reach(of: e, look).misses(p, by: Self.reachMargin)
    }

    private func reach(of e: Element, _ look: Look) -> Area {
        if !e.touched, let known = look.reach { return known }
        let reach = e.isLazy ? .everywhere : e.children.reduce(Area.nowhere) { $0.joined(outerReach(of: $1)) }
        look.reach = reach
        e.touched = false
        return reach
    }

    private func outerReach(of child: Element) -> Area {
        let look = look(child)
        if look.skipped { return .nowhere }
        let inner = !child.hasChildren || look.bounded ? Area.nowhere : reach(of: child, look)
        if child.kind.isTransparent { return inner }
        if cubes.rest(child) != nil { return .everywhere }
        let frame = child.frame, own = Area(CGRect(origin: .zero, size: frame.size)).joined(inner)
        guard look.moves(child) else {
            let x = frame.origin.x.native, y = frame.origin.y.native
            return Area(left: own.left + x, top: own.top + y, right: own.right + x, bottom: own.bottom + y)
        }
        let outer = Self.pose(child).area(own.rect)
        return outer.width.isFinite && outer.height.isFinite ? outer : .everywhere
    }
}
