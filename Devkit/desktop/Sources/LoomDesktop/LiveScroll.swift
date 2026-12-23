import CLoomHost
import Foundation
import LoomCore

extension Screen: DocumentEventHost {
    var documentEventTime: Double { clock.now }

    func updateNow() { loom_host_redraw() }

    func scrollLive(_ step: ScrollStep, on e: Element, precise: Bool) {
        guard step.axis == .vertical, e.kind == .scroll, runtime.hasHandler(Self.liveScrollHandler) else { return apply(step, to: e) }
        if documentLiveScroll !== e {
            endLiveScroll()
            reportLiveScroll(e, started: true)
        }
        apply(step, to: e)
        reportLiveScrollStep(e)
        cancelLiveEnd()
        cancelLiveEnd = clock.schedule(precise ? scrollRouter.gestureTimeout : Self.wheelRest) { [weak self] in self?.endLiveScroll() }
    }

    func endLiveScroll() {
        cancelLiveEnd()
        if let e = documentLiveScroll { reportLiveScroll(e, started: false) }
    }
}
