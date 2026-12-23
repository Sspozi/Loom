import Foundation
import LoomCore

struct LoomStripWheel<Event: LoomInputEvent> {
    private(set) var buffered: [Event] = []
    private weak var strip: Element?
    private var isLatched = false
    private var isUndecided = false

    mutating func target(of event: Event, releasing released: inout [Event], strip find: () -> Element?) -> Element? {
        let phase = event.eventPhase, momentum = event.eventMomentum
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continues = isUndecided && phase.contains(.began) && !buffered.isEmpty
            isLatched = true
            strip = find()
            isUndecided = strip?.style.stripWheel == true
            if !continues || !isUndecided { buffered.removeAll() }
            released.removeAll()
            return decide(event, releasing: &released)
        }
        if phase.isEmpty && momentum.isEmpty { unlatch() }
        guard isLatched else { return find().flatMap { Self.takes(event, $0) ? $0 : nil } }
        let target = decide(event, releasing: &released)
        if momentum.contains(.ended) || phase.contains(.cancelled) { unlatch() }
        guard let target, target.rendered, target.contentSize.width > target.frame.width else { return nil }
        return target
    }

    private mutating func decide(_ event: Event, releasing released: inout [Event]) -> Element? {
        guard let strip else { return nil }
        guard isUndecided else { return strip }
        guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else {
            buffered.append(event)
            return strip
        }
        isUndecided = false
        guard Self.isHorizontal(event) else {
            self.strip = nil
            released = buffered
            buffered.removeAll()
            return nil
        }
        buffered.removeAll()
        return strip
    }

    private mutating func unlatch() {
        isLatched = false
        strip = nil
        isUndecided = false
        buffered.removeAll()
    }

    private static func takes(_ event: Event, _ strip: Element) -> Bool {
        !strip.style.stripWheel || isHorizontal(event)
    }

    private static func isHorizontal(_ event: Event) -> Bool {
        abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
    }
}
