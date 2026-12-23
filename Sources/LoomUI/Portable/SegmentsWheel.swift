import Foundation
import LoomCore

protocol LoomSegmentsWheelTarget: AnyObject {
    var maximumScrollOffset: CGFloat { get }
    func scrollWheel(deltaX: CGFloat, deltaY: CGFloat, shift: Bool) -> Bool
}

struct LoomSegmentsWheel<Event: LoomInputEvent> {
    enum Route {
        case consumed
        case passes(earlier: [Event])
    }

    private struct Latch {
        weak var target: LoomSegmentsWheelTarget?
        var wheel = LoomWheelAxis()
        var buffered: [Event] = []
    }

    private var latch: Latch?

    var isLatched: Bool { latch?.target != nil }

    mutating func route(_ event: Event, target: () -> LoomSegmentsWheelTarget?) -> Route {
        let phase = event.eventPhase, momentum = event.eventMomentum
        if phase.isEmpty && momentum.isEmpty {
            latch = nil
            let scrolled = target()?.scrollWheel(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, shift: event.eventModifiers.contains(.shift))
            return scrolled == true ? .consumed : .passes(earlier: [])
        }
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continues = phase.contains(.began) && latch?.wheel.axis == nil && isLatched
            if !continues { latch = target().flatMap { $0.maximumScrollOffset > 0 ? Latch(target: $0) : nil } }
        }
        guard var current = latch, let layer = current.target else {
            latch = nil
            return .passes(earlier: [])
        }
        let route = advance(&current, on: layer, with: event, ended: phase.contains(.ended) || phase.contains(.cancelled) || !momentum.isEmpty)
        latch = momentum.contains(.ended) || phase.contains(.cancelled) ? nil : current
        return route
    }

    private func advance(_ latch: inout Latch, on target: LoomSegmentsWheelTarget, with event: Event, ended: Bool) -> Route {
        if latch.wheel.axis == nil { latch.buffered.append(event) }
        guard let move = latch.wheel.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, ended: ended) else { return .consumed }
        let earlier = latch.buffered.dropLast()
        latch.buffered = []
        guard move.axis == .horizontal else { return .passes(earlier: Array(earlier)) }
        _ = target.scrollWheel(deltaX: move.distance, deltaY: 0, shift: false)
        return .consumed
    }
}
