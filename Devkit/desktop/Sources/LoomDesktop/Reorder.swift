import Foundation
import LoomCore

final class Reorder {
    private struct Slide {
        let from: CGPoint
        let start: Double
        let duration: Double
        let curve: LoomTimingCurve

        func remaining(at time: Double) -> CGPoint {
            let left = CGFloat(1 - curve.value(at: (time - start) / duration))
            return CGPoint(x: from.x * left, y: from.y * left)
        }
    }

    static let holdDelay = 0.35

    let loop: Element
    let row: Element
    let container: Element
    var drag: ReorderDrag
    var cancelHold: (() -> Void)?
    private let session: LoomLayoutSession
    private let pressedContent: Affine
    private var pointer: CGPoint?
    private var order: [Int]?
    private var slots: [CGRect] = []
    private var settling: Slide?
    private var gapSliding: Slide?
    private var slides: [ObjectIdentifier: Slide] = [:]

    init?(_ loop: Element, _ row: Element, session: LoomLayoutSession, at p: CGPoint) {
        guard let container = row.layoutChildren.first?.layoutParent, let index = loop.reorderIndex(of: row), let range = loop.movableRange(around: index),
              let back = Painter.content(container).inverse else { return nil }
        (self.loop, self.row, self.container, self.session, pressedContent) = (loop, row, container, session, back)
        drag = ReorderDrag(from: index, range: range, down: back.apply(p), row: Self.slot(row), horizontal: container.rowLineIsHorizontal, hold: loop.style.hold,
                           grid: loop.isLazyGrid || container.kind == .grid && row.layoutChildren.count == 1, lazy: loop.isLazy)
    }

    var hasPlate: Bool { !drag.hold && !drag.horizontal }
    var slot: CGRect { Self.slot(row) }

    var isCurrent: Bool {
        guard row.parent === loop, loop.reorderIndex(of: row) == drag.hole, loop.displayOrder == order else { return false }
        var top = loop
        while let parent = top.parent { top = parent }
        return top === session.runtime.root
    }

    var scroll: Element? {
        var node: Element? = container
        while let e = node {
            if e.kind == (drag.horizontal ? .hscroll : .scroll) { return e }
            node = e.parent
        }
        return nil
    }

    private static func slot(_ row: Element) -> CGRect {
        let slot = row.layoutChildren.reduce(CGRect.null) { $0.union($1.frame) }
        return slot.isNull ? .zero : slot
    }

    private func content(_ p: CGPoint) -> CGPoint { Painter.content(container).inverse?.apply(p) ?? p }

    func startsLift(at p: CGPoint) -> Bool { drag.startsLift(at: pressedContent.apply(p)) }

    func lift() -> Bool {
        order = loop.displayOrder
        guard isCurrent else { return false }
        if !drag.lazy { slots = loop.rowSlots(in: container) }
        drag.lift(at: slot.origin)
        return true
    }

    func position(at time: Double) -> CGPoint {
        let base = drag.phase == .dragging ? target : slot.origin, left = settling?.remaining(at: time) ?? .zero
        return CGPoint(x: base.x + left.x, y: base.y + left.y)
    }

    private var target: CGPoint {
        guard let pointer else { return slot.origin }
        let edge = scroll.map { content(Painter.content($0).apply(.zero)) }
        return drag.position(at: content(pointer), from: drag.origin, contentStart: drag.horizontal ? edge?.x : edge?.y ?? content(.zero).y)
    }

    func follow(_ p: CGPoint, at time: Double) {
        let start = position(at: time)
        pointer = p
        let end = target
        guard start != end, drag.springsToPointer() else { return }
        settling = Slide(from: CGPoint(x: start.x - end.x, y: start.y - end.y), start: time, duration: 0.2, curve: LoomTimingCurve(.named("easeOut")))
    }

    func moveHole(under p: CGPoint, in size: CGSize, at time: Double) {
        guard let found = loop.reorderTarget(at: content(p), moving: row, from: drag.hole, slots: slots, in: container, grid: drag.grid) else { return }
        let index = drag.destination(found) { session.runtime.realize(loop, row: $0)?.isMovableRow == true }
        guard index != drag.hole else { return }
        var before: [ObjectIdentifier: (link: ElementLink, origin: CGPoint)] = [:]
        for other in loop.children where other !== row {
            let at = Self.slot(other).origin, shift = slide(of: other, at: time)
            before[ObjectIdentifier(other)] = (other.link, CGPoint(x: at.x + shift.x, y: at.y + shift.y))
        }
        let left = gapSlide(at: time), old = CGPoint(x: slot.minX + left.x, y: slot.minY + left.y)
        guard shift(to: index, in: size) else { return }
        slides = [:]
        for other in loop.children {
            let id = ObjectIdentifier(other)
            if let start = before[id], start.link === other.link { slides[id] = slide(from: start.origin, to: Self.slot(other).origin, at: time) }
        }
        gapSliding = slide(from: old, to: slot.origin, at: time)
    }

    private func shift(to index: Int, in size: CGSize) -> Bool {
        let offsets = scrolls.map { ($0, $0.scrollOffset, $0.sticksToBottom) }
        guard session.runtime.moveRow(loop, from: drag.hole, to: index) else { return false }
        drag.moveHole(to: index)
        order = loop.displayOrder
        _ = session.layout(in: size)
        for (e, offset, sticks) in offsets {
            e.scrollOffset = offset
            e.sticksToBottom = sticks
        }
        return true
    }

    private var scrolls: [Element] {
        var found: [Element] = [], node: Element? = container
        while let e = node {
            if e.kind.isScroll { found.append(e) }
            node = e.parent
        }
        return found
    }

    func revert(in size: CGSize) {
        if drag.hasMoved, isCurrent { _ = shift(to: drag.from, in: size) }
    }

    func drop(at time: Double) -> Double {
        let at = position(at: time), slot = slot.origin
        drag.land()
        settling = slide(from: at, to: slot, at: time)
        return settling?.duration ?? 0
    }

    private func slide(from: CGPoint, to: CGPoint, at time: Double) -> Slide? {
        guard from != to else { return nil }
        return Slide(from: CGPoint(x: from.x - to.x, y: from.y - to.y), start: time, duration: drag.hold ? 0.2 : 0.25, curve: LoomTimingCurve(.named(drag.hold ? "easeOut" : "default")))
    }

    func slide(of row: Element, at time: Double) -> CGPoint { slides[ObjectIdentifier(row)]?.remaining(at: time) ?? .zero }

    func gapSlide(at time: Double) -> CGPoint { gapSliding?.remaining(at: time) ?? .zero }

    func isMoving(at time: Double) -> Bool {
        func moves(_ slide: Slide?) -> Bool { slide.map { time < $0.start + $0.duration } ?? false }
        return moves(settling) || moves(gapSliding) || slides.values.contains { moves($0) }
    }
}

extension Screen {
    func rowMoves(_ e: Element) -> [ReorderMove.Action] {
        guard reorder == nil, !e.style.disabled, let (loop, row) = e.reorderableRow, let index = loop.reorderIndex(of: row), let range = loop.movableRange(around: index, reach: 1) else { return [] }
        return ReorderMove.actions(from: index, in: range, horizontal: row.layoutChildren.first?.layoutParent?.rowLineIsHorizontal == true) { runtime.environment?.localized($0) }
    }

    func moveRow(of e: Element, by offset: Int) {
        guard let (loop, row) = e.reorderableRow, let from = loop.reorderIndex(of: row) else { return }
        runtime.realize(loop, row: from + offset)
        guard let range = loop.movableRange(around: from, reach: 1), let to = ReorderMove.destination(from: from, by: offset, in: range), runtime.moveRow(loop, from: from, to: to) else { return }
        runtime.performMove(loop, from: from, to: to)
    }
}
