import Foundation
import LoomCore

struct LoomSwipeWheel<Held> {
    enum State {
        case idle
        case waitingForDirection(Held)
        case tracking(translation: CGFloat, skipsNextChange: Bool)
        case suppressingMomentum
    }

    enum Step: Equatable {
        case ignore
        case report
        case update(CGFloat)
        case end(translation: CGFloat, updates: Bool, cancelled: Bool, consumes: Bool)
    }

    private(set) var state = State.idle

    var isTracking: Bool {
        guard case .tracking = state else { return false }
        return true
    }

    static func isVertical(dx: CGFloat, dy: CGFloat) -> Bool { dy != 0 && abs(dy) >= abs(dx) }

    static func canStart(dx: CGFloat, dy: CGFloat, needsHorizontal: Bool) -> Bool {
        !needsHorizontal || (dy == 0 && dx != 0)
    }

    static func direction(dx: CGFloat, dy: CGFloat, phase: LoomEventPhase) -> CGFloat? {
        guard phase == .began || phase == .changed, abs(dx) > abs(dy) else { return nil }
        return dx > 0 ? 1 : -1
    }

    mutating func reset() { state = .idle }

    mutating func consumesMomentum(_ momentum: LoomEventPhase) -> Bool {
        switch state {
        case .tracking: return true
        case .suppressingMomentum:
            if momentum.contains(.ended) || momentum.contains(.cancelled) { state = .idle }
            return true
        case .idle, .waitingForDirection: return false
        }
    }

    mutating func track(_ phase: LoomEventPhase, dx: CGFloat, needsHorizontal: Bool) -> Step? {
        guard case let .tracking(translation, skipsNextChange) = state else { return nil }
        switch phase {
        case .changed:
            let next = skipsNextChange ? translation : translation + dx
            state = .tracking(translation: next, skipsNextChange: false)
            return .update(next)
        case .stationary: return .report
        case .ended, .cancelled:
            let delta = !needsHorizontal && phase == .ended ? dx : 0
            state = needsHorizontal ? .idle : .suppressingMomentum
            return .end(translation: translation + delta, updates: delta != 0, cancelled: !needsHorizontal && phase == .cancelled, consumes: !needsHorizontal)
        default: return .ignore
        }
    }

    mutating func hold(_ held: Held) { state = .waitingForDirection(held) }

    mutating func begin(dx: CGFloat, needsHorizontal: Bool) -> CGFloat? {
        state = .tracking(translation: needsHorizontal ? 0 : dx, skipsNextChange: needsHorizontal)
        return needsHorizontal ? nil : dx
    }

    mutating func release() -> Held? {
        guard case let .waitingForDirection(held) = state else { return nil }
        state = .idle
        return held
    }
}

protocol LoomSwipeWheelHost: AnyObject {
    associatedtype WheelEvent
    associatedtype HeldWheelEvent
    var revealWheel: LoomSwipeWheel<HeldWheelEvent> { get set }
    var revealWheelCandidate: Element? { get set }
    var requiresHorizontalRevealStart: Bool { get }
    var allowsRevealDirection: ((CGFloat) -> Bool)? { get }
    var isRevealScrollInverted: Bool { get }
    var isRevealActive: Bool { get }
    var isRevealOpen: Bool { get }
    var revealedElement: Element? { get }
    func revealScrollDelta(_ event: WheelEvent) -> CGPoint
    func heldRevealScroll(_ event: WheelEvent, at point: CGPoint) -> HeldWheelEvent
    func revealElement(at point: CGPoint) -> Element?
    func beginReveal(_ element: Element, direction: CGFloat) -> Bool
    func updateReveal(translation: CGFloat, velocity: CGFloat?)
    func endReveal(translation: CGFloat, velocity: CGFloat?, cancelled: Bool)
    func closeReveal(animated: Bool)
    func revealScrollStarted()
    func claimRevealScroll(_ event: WheelEvent)
    func replayRevealScroll(_ held: HeldWheelEvent)
}

extension LoomSwipeWheelHost {
    func revealScrollWheel(_ event: WheelEvent, phase: LoomEventPhase, momentum: LoomEventPhase, at point: CGPoint?) -> Bool {
        if !momentum.isEmpty { return revealWheel.consumesMomentum(momentum) }
        if phase == .mayBegin {
            return !requiresHorizontalRevealStart && point.flatMap { revealElement(at: $0) } != nil
        }
        let delta = revealScrollDelta(event)
        let dy = delta.y
        let dx = isRevealScrollInverted ? delta.x : -delta.x
        if phase == .began {
            if revealWheel.isTracking { closeReveal(animated: true) }
            revealWheel.reset()
            let canStart = LoomSwipeWheel<HeldWheelEvent>.canStart(dx: dx, dy: dy, needsHorizontal: requiresHorizontalRevealStart)
            revealWheelCandidate = canStart ? point.flatMap { revealElement(at: $0) } : nil
        } else if let step = revealWheel.track(phase, dx: dx, needsHorizontal: requiresHorizontalRevealStart) {
            switch step {
            case .ignore: break
            case .report: claimRevealScroll(event)
            case let .update(translation):
                updateReveal(translation: translation, velocity: nil)
                claimRevealScroll(event)
            case let .end(translation, updates, cancelled, consumes):
                if updates { updateReveal(translation: translation, velocity: nil) }
                endReveal(translation: translation, velocity: nil, cancelled: cancelled)
                return consumes
            }
            return true
        }
        if requiresHorizontalRevealStart, phase == .ended || phase == .cancelled { return false }
        guard isRevealActive || revealWheelCandidate != nil else { return false }
        let vertical = LoomSwipeWheel<HeldWheelEvent>.isVertical(dx: dx, dy: dy)
        guard let row = revealWheelCandidate else {
            if vertical && isRevealOpen { closeReveal(animated: true) }
            return false
        }
        if dx == 0 && dy == 0 {
            if phase == .began, let point {
                revealWheel.hold(heldRevealScroll(event, at: point))
                return true
            }
            if phase == .changed || phase == .stationary { return true }
        }
        revealWheelCandidate = nil
        if let direction = LoomSwipeWheel<HeldWheelEvent>.direction(dx: dx, dy: dy, phase: phase),
           revealedElement === row || allowsRevealDirection?(row.rightToLeft ? -direction : direction) != false,
           beginReveal(row, direction: direction) {
            revealScrollStarted()
            if let translation = revealWheel.begin(dx: dx, needsHorizontal: requiresHorizontalRevealStart) { updateReveal(translation: translation, velocity: nil) }
            claimRevealScroll(event)
            return true
        }
        if let held = revealWheel.release(), vertical { replayRevealScroll(held) }
        if vertical && isRevealOpen { closeReveal(animated: true) }
        return false
    }
}
