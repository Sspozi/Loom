import Foundation
import LoomCore

struct PinnedRow {
    let row: Element
    let dy: CGFloat

    init?(_ loop: Element) {
        guard loop.kind == .forEach else { return nil }
        self.init(loop, loop.pinnedHeader)
    }

    init?(_ loop: Element, _ pin: (row: Element, dy: CGFloat)?) {
        guard let pin else { return nil }
        var node = loop.parent
        while let parent = node, parent.kind.isTransparent {
            if parent.kind == .forEach { return nil }
            node = parent.parent
        }
        (row, dy) = pin
    }

    func canvas(_ canvas: Canvas) -> Canvas {
        var shifted = canvas
        shifted.t = canvas.t.moved(0, Double(dy))
        return shifted
    }

    func content(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: p.y - dy) }

    static func shift(of e: Element) -> CGFloat {
        var child = e
        while let parent = child.parent, parent.kind.isTransparent {
            if let pin = PinnedRow(parent) { return pin.row === child ? pin.dy : 0 }
            child = parent
        }
        return 0
    }
}

extension Painter {
    func pin(of loop: Element) -> PinnedRow? { loop.kind == .forEach ? PinnedRow(loop, headers.pinnedHeader(of: loop)) : nil }

    func pins(in list: Element) -> [PinnedRow] {
        guard headers.mayPin(in: list) else { return [] }
        var found: [PinnedRow] = []
        func visit(_ e: Element) {
            for child in e.children where child.kind.isTransparent {
                if child.kind != .forEach { visit(child) } else if let pin = pin(of: child) { found.append(pin) }
            }
        }
        visit(list)
        return found
    }

    func paints(_ e: Element, at p: CGPoint, in row: Element) -> Bool {
        let look = look(e)
        let covered = covers(e, look, at: p)
        guard covered || look.draws else { return false }
        var node: Element? = e
        while let x = node, x !== row {
            if x.style.opacity <= 0.001 { return false }
            node = x.parent
        }
        return covered || e.kind != .text || type.placed(e).covers(p)
    }

    private func covers(_ e: Element, _ look: Look, at p: CGPoint) -> Bool {
        let size = e.frame.size
        func onEdge(_ width: CGFloat) -> Bool {
            width > 0 && (p.x < width || p.y < width || p.x >= size.width - width || p.y >= size.height - width)
        }
        switch look.surface {
        case .none: return false
        case let .plain(ink, border, edge):
            if (ink?.a ?? 0) > 0 { return true }
            return edge.a > 0 && onEdge(CGFloat(border))
        case .custom:
            let s = e.style
            if !s.pathData.isEmpty || s.gradient != .null || s.backdrop != .null || s.mask != .null || s.shader != .null { return true }
            if (ink(e)?.a ?? 0) > 0 { return true }
            guard palette.ink(s.borderColor, "separator").a > 0 else { return false }
            if let sides = s.borderSides.fields {
                return p.x < CGFloat(sides["leading"]?.asDouble ?? 0) || p.x >= size.width - CGFloat(sides["trailing"]?.asDouble ?? 0)
                    || p.y < CGFloat(sides["top"]?.asDouble ?? 0) || p.y >= size.height - CGFloat(sides["bottom"]?.asDouble ?? 0)
            }
            return onEdge(s.borderWidth)
        }
    }
}

extension Affine {
    func pinned(_ child: Element, in parent: Element) -> Affine {
        guard let pin = PinnedRow(parent), pin.row === child else { return self }
        return then(.translation(0, Double(pin.dy)))
    }
}
