import Foundation
import LoomCore

struct LoomSelectionLensPlan {
    struct Render: Equatable {
        let selection: CGRect?
        let lifted: Bool
        let transition: LoomSegmentsTransition
    }

    enum Timer: Equatable {
        case travel
        case drop
    }

    struct Step: Equatable {
        var cancelsTravel = false
        var cancelsDrop = false
        var render: Render?
        var timer: Timer?
        var delay: TimeInterval = 0
    }

    static let growDuration: TimeInterval = 0.3
    static let travelDelay: TimeInterval = 0.1
    static let travelDuration: TimeInterval = 0.4
    static let minimumLift: TimeInterval = 0.35
    static let dropDuration: TimeInterval = 0.45
    static let metalDuration: TimeInterval = 0.34
    static let liftOutset = CGSize(width: 10, height: 8)

    private(set) var hasTravel = false
    private(set) var hasDrop = false
    private var liftedAt: TimeInterval?
    private var resting: CGRect?
    private var selection: CGRect?

    var isLifted: Bool { liftedAt != nil }

    mutating func request(_ frame: CGRect?) {
        selection = frame
    }

    mutating func updateMetal(lifted: Bool, now: @autoclosure () -> TimeInterval) -> Step {
        liftedAt = lifted ? (liftedAt ?? now()) : nil
        var step = Step(render: Render(selection: selection, lifted: lifted, transition: .spring(Self.metalDuration)))
        cancelTravel(&step)
        cancelDrop(&step)
        return step
    }

    mutating func update(lifted: Bool, transition: LoomSegmentsTransition, now: @autoclosure () -> TimeInterval) -> Step {
        var step = Step()
        if lifted {
            cancelDrop(&step)
            if liftedAt == nil {
                liftedAt = now()
                if let resting, let selection, abs(resting.midX - selection.midX) > 1 {
                    step.render = Render(selection: resting, lifted: true, transition: .spring(Self.growDuration))
                    hasTravel = true
                    step.timer = .travel
                    step.delay = Self.travelDelay
                    return step
                }
            }
            if !hasTravel { step.render = Render(selection: selection, lifted: true, transition: transition) }
            return step
        }
        guard let started = liftedAt else {
            step.render = Render(selection: selection, lifted: false, transition: transition)
            return step
        }
        let remaining = Self.minimumLift - (now() - started)
        if remaining > 0 {
            if hasDrop { return step }
            if !hasTravel {
                step.render = Render(selection: selection, lifted: true, transition: .spring(Self.travelDuration))
            }
            hasDrop = true
            step.timer = .drop
            step.delay = remaining
            return step
        }
        cancelTravel(&step)
        liftedAt = nil
        step.render = Render(selection: selection, lifted: false,
                             transition: transition == .immediate ? .spring(Self.dropDuration) : transition)
        return step
    }

    mutating func fire(_ timer: Timer) -> Render? {
        switch timer {
        case .travel:
            hasTravel = false
            guard liftedAt != nil else { return nil }
            return Render(selection: selection, lifted: true, transition: .spring(Self.travelDuration))
        case .drop:
            hasDrop = false
            liftedAt = nil
            return Render(selection: selection, lifted: false, transition: .spring(Self.dropDuration))
        }
    }

    mutating func lensFrame(selection: CGRect?, lifted: Bool) -> CGRect? {
        guard let frame = selection, frame.width > 0, frame.height > 0 else { return nil }
        guard lifted else {
            resting = frame
            return frame
        }
        return frame.insetBy(dx: -Self.liftOutset.width, dy: -Self.liftOutset.height)
    }

    mutating func settle() {
        hasTravel = false
        hasDrop = false
        liftedAt = nil
        resting = nil
    }

    private mutating func cancelTravel(_ step: inout Step) {
        step.cancelsTravel = hasTravel
        hasTravel = false
    }

    private mutating func cancelDrop(_ step: inout Step) {
        step.cancelsDrop = hasDrop
        hasDrop = false
    }
}

struct LoomSelectionLensMode {
    private(set) var isEnabled: Bool?

    mutating func update(permitted: Bool, available: @autoclosure () -> Bool, enabled: @autoclosure () -> Bool) -> Bool {
        let next = permitted && available() && enabled()
        guard next != isEnabled else { return false }
        isEnabled = next
        return true
    }

    static func pillOpacity(hasLens: Bool) -> Float { hasLens ? 0 : 1 }
}
