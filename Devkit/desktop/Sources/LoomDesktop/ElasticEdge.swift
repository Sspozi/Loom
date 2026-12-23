import CLoomHost
import Foundation
import LoomCore

struct ElasticEdge {
    static let longestHold = 2.0
    static let smallestPull = 0.01
    private static let give = 0.55
    private static let pace = 12.5

    private(set) weak var element: Element?
    let atTop: Bool
    let point: CGPoint
    var cancel: () -> Void = {}
    private var drag = 0.0
    private var speed = 0.0
    private var released: Double?
    private var placed: CGFloat = 0

    init(_ element: Element, atTop: Bool, at point: CGPoint) {
        self.element = element
        self.atTop = atTop
        self.point = point
    }

    static func allows(_ e: Element, atTop: Bool) -> Bool { e.kind == .scroll && (atTop ? e.style.elastic.top : e.style.elastic.bottom) }

    var isHeld: Bool { released == nil }

    private func pulled(at time: Double) -> Double {
        guard let released else { return drag }
        let age = max(0, time - released)
        return (drag + (speed + drag * Self.pace) * age) * exp(-Self.pace * age)
    }

    private func stretch(at time: Double) -> CGFloat {
        guard let length = element.map({ Double($0.frame.height) }), length > 0 else { return 0 }
        return CGFloat((1 - 1 / (max(0, pulled(at: time)) * Self.give / length + 1)) * length)
    }

    mutating func pull(by dy: Double, at time: Double) -> Double {
        drag = pulled(at: time) + (atTop ? dy : -dy)
        (released, speed) = (nil, 0)
        guard drag < 0 else { return 0 }
        defer { drag = 0 }
        return atTop ? drag : -drag
    }

    mutating func release(at time: Double, speed: Double = 0) {
        (released, self.speed) = (time, speed)
    }

    func isOver(at time: Double) -> Bool {
        guard let released else { return false }
        return time - released > 1 / Self.pace && stretch(at: time) < 0.5
    }

    func isPlaced(in e: Element) -> Bool {
        abs((atTop ? -e.scrollOffset.y : e.scrollOffset.y - e.maxScrollOffset) - placed) < 0.5
    }

    mutating func offset(in e: Element, at time: Double) -> CGFloat {
        placed = stretch(at: time)
        return atTop ? -placed : e.maxScrollOffset + placed
    }
}

extension Screen {
    func pullEdge(_ p: CGPoint, dx: Double, dy: Double) -> Double? {
        for child in nested.values {
            if let rest = child.pullEdge(child.local(p), dx: dx, dy: dy) { return rest }
        }
        guard var edge = elasticEdge, let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e), !edge.isOver(at: clock.now),
              edge.isHeld || abs(dy) > abs(dx) && !scrollRouter.isClaimed(at: clock.now) && hit(p, { $0 === e }) != nil else { return nil }
        let rest = edge.pull(by: dy, at: clock.now)
        scrollRouter.lockedAxis = .vertical
        scrollRouter.ownerID = String(describing: ObjectIdentifier(e))
        scrollRouter.lastEventTime = clock.now
        hold(edge)
        if rest != 0 { dropEdge() }
        hoverAfterScroll(p)
        return rest
    }

    func stretchEdge(_ p: CGPoint, by dy: Double) {
        let owner = glideOwner
        if owner == nil, let child = child(p) { return child.stretchEdge(child.local(p), by: dy) }
        guard owner == nil || owner?.kind == .scroll,
              let e = owner?.element ?? hit(p, { $0.kind == .scroll && $0.maxScrollOffset > 0 })?.element ?? hit(p, { $0.kind == .scroll && $0.style.elastic != .none })?.element,
              ElasticEdge.allows(e, atTop: dy > 0), dy > 0 ? e.scrollOffset.y <= 0 : e.scrollOffset.y >= e.maxScrollOffset else { return }
        dropEdge()
        var edge = ElasticEdge(e, atTop: dy > 0, at: p)
        _ = edge.pull(by: dy, at: clock.now)
        hold(edge)
    }

    func bounceEdge(_ e: Element, at p: CGPoint, by dy: Double, since last: Double?) {
        guard !reducesMotion, ElasticEdge.allows(e, atTop: dy > 0) else { return }
        let step = last.map { min(0.1, max(1.0 / 240, clock.now - $0)) } ?? 1.0 / 60
        dropEdge()
        var edge = ElasticEdge(e, atTop: dy > 0, at: p)
        edge.release(at: clock.now, speed: abs(dy) / step / 2)
        elasticEdge = edge
        loom_host_redraw()
    }

    @discardableResult
    func releaseEdge(movedTo p: CGPoint? = nil) -> Bool {
        var released = false
        for child in nested.values where child.releaseEdge(movedTo: p.map(child.local)) { released = true }
        guard var edge = elasticEdge, edge.isHeld, edge.point != p else { return released }
        edge.cancel()
        if reducesMotion {
            dropEdge()
        } else {
            edge.release(at: clock.now)
            elasticEdge = edge
        }
        loom_host_redraw()
        return true
    }

    func stepEdge() {
        guard var edge = elasticEdge else { return }
        guard let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e), ElasticEdge.allows(e, atTop: edge.atTop), !edge.isOver(at: clock.now) else { return dropEdge() }
        guard !edge.isHeld else { return }
        apply(step(&edge, e), to: e)
        elasticEdge = edge
    }

    private func step(_ edge: inout ElasticEdge, _ e: Element) -> ScrollStep {
        e.elasticOffsets = true
        let offset = edge.offset(in: e, at: clock.now)
        return ScrollStep(targetID: "", axis: .vertical, newOffset: Double(offset), consumed: Double(offset - e.scrollOffset.y))
    }

    private func hold(_ held: ElasticEdge) {
        guard let e = held.element else { return }
        var edge = held
        edge.cancel()
        scrollLive(step(&edge, e), on: e, precise: true)
        edge.cancel = clock.schedule(Self.endsScrollAtRest ? scrollRouter.gestureTimeout : ElasticEdge.longestHold) { [weak self] in _ = self?.releaseEdge() }
        elasticEdge = edge
        loom_host_redraw()
    }

    private func dropEdge() {
        guard let edge = elasticEdge else { return }
        elasticEdge = nil
        edge.cancel()
        guard let e = edge.element else { return }
        e.elasticOffsets = false
        guard edge.isPlaced(in: e) else { return }
        let offset = edge.atTop ? 0 : e.maxScrollOffset
        apply(ScrollStep(targetID: "", axis: .vertical, newOffset: Double(offset), consumed: Double(offset - e.scrollOffset.y)), to: e)
    }
}
