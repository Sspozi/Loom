import Foundation
import LoomCore

extension LoomDrawnRows {
    enum Place {
        case kept, gone, entering, waiting
    }

    @inline(__always) func place(of frame: CGRect, drawn: Bool, in visible: CGRect) -> Place {
        guard frame.intersects(visible.insetBy(dx: -keepMargin, dy: -keepMargin)) else { return .gone }
        if drawn { return .kept }
        return frame.intersects(visible.insetBy(dx: -createMargin, dy: -createMargin)) ? .entering : .waiting
    }

    @inline(__always) func projects(_ waiting: CGRect, in visible: CGRect) -> Bool {
        createMargin < keepMargin && waiting.intersects(visible.insetBy(dx: prefetchSlack - keepMargin, dy: prefetchSlack - keepMargin))
    }
}

enum LoomCulling {
    @inline(__always) static func isCandidate(_ e: Element) -> Bool {
        let parent = e.layoutParentKind
        return parent == .list || parent == .hlist || parent == .scroll || parent == .hscroll
    }

    @inline(__always) static func touches(_ frame: CGRect, _ visible: CGRect) -> Bool {
        frame.origin.x <= visible.origin.x + visible.size.width && visible.origin.x <= frame.origin.x + frame.size.width
            && frame.origin.y <= visible.origin.y + visible.size.height && visible.origin.y <= frame.origin.y + frame.size.height
    }

    @inline(__always) static func placesChildren(_ e: Element) -> Bool {
        switch e.kind {
        case .vstack, .hstack, .grid, .wrap: return true
        default: return false
        }
    }

    @inline(never) static func cullsChildren(_ e: Element, in visible: CGRect, chained: Bool) -> Bool {
        let frame = e.frame
        if frame.origin.x >= visible.origin.x && frame.origin.y >= visible.origin.y
            && frame.origin.x + frame.size.width <= visible.origin.x + visible.size.width
            && frame.origin.y + frame.size.height <= visible.origin.y + visible.size.height { return false }
        return (chained || e.layoutParentKind?.isScroll == true) && e.style.drawsInFrame
    }
}

struct LoomPlainViews {
    static let largestTree = 64

    private var hosted: UInt64
    private var generation: UInt16 = 1

    init(hosting kinds: Set<NodeKind>) {
        hosted = Self.bits(kinds)
    }

    mutating func host(_ kinds: Set<NodeKind>) {
        hosted = Self.bits(kinds)
        generation = generation >= 1 << 14 ? 1 : generation + 1
    }

    @inline(__always) func hosts(_ kind: NodeKind) -> Bool {
        hosted & UInt64(1) << kind.rawValue != 0
    }

    func isPlain(_ e: Element) -> Bool {
        let known = e.cullPlain
        if known >> 1 == generation { return known & 1 == 1 }
        var budget = Self.largestTree
        let plain = drawsInFrame(e, &budget)
        e.cullPlain = generation << 1 | (plain ? 1 : 0)
        return plain
    }

    private func drawsInFrame(_ e: Element, _ budget: inout Int) -> Bool {
        budget -= 1
        let kind = e.kind
        if budget < 0 || kind == .textField || kind.isScroll || kind == .list || kind == .hlist || kind == .particles || hosts(kind) || !e.style.drawsInFrame { return false }
        let children = e.children
        var i = 0
        while i < children.count {
            if !drawsInFrame(children[i], &budget) { return false }
            i += 1
        }
        return true
    }

    private static func bits(_ kinds: Set<NodeKind>) -> UInt64 {
        kinds.reduce(0) { $0 | UInt64(1) << $1.rawValue }
    }
}

enum LoomStillViews {
    static func mayRest(_ e: Element) -> Bool {
        switch e.kind {
        case .vstack, .hstack, .zstack, .text, .image, .spacer, .divider, .rect, .circle, .grid, .wrap, .svg, .button, .conditional, .forEach, .group, .bind, .waveform, .radialProgress, .progress:
            break
        case .media:
            if e.renderObject == nil { return false }
        default:
            return false
        }
        if e.hasDynamicRows { return false }
        guard e.hasExtendedStyle else { return true }
        let s = e.style
        return !(s.aboveNatives || s.belowNatives || s.zIndex != 0 || s.cube != .null || s.glassGroup >= 0 || s.hasSurface || s.maskContent
            || !s.blend.isEmpty || s.mask != .null)
    }

    static func childrenRest(_ e: Element) -> Bool {
        let children = e.children
        var i = 0
        while i < children.count {
            if !children[i].walkStatic { return false }
            i += 1
        }
        return true
    }
}
