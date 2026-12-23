import CLoomHost
import LoomCore
import LoomGeometry

final class ScrollActions {
    private struct Motion {
        weak var scroll: Element?
        weak var target: Element?
        let request: LoomScrollRequest
        let displacement: CGFloat
        var to: CGFloat
        let start: Double
    }

    private var motions: [ObjectIdentifier: Motion] = [:]
    private var requests: [LoomScrollRequest] = []

    func install(in libraries: LoomLibraries, for document: Document) -> LoomLibraries {
        let actions: [String: ([Value]) -> LoomScrollRequest?] = [
            "scroll.to": LoomScrollRequest.parseScrollTo,
            "scroll.by": LoomScrollRequest.parseScrollBy,
            "scroll.toOffset": LoomScrollRequest.parseScrollToOffset,
            "scroll.reveal": LoomScrollRequest.parseScrollReveal
        ]
        guard document.functions.contains(where: { actions[$0] != nil }) else { return libraries }
        let result = LoomLibraries().merged(with: libraries)
        for (name, parse) in actions where document.functions.contains(name) {
            result.implementAction(name) { [weak self] args, _ in
                guard let self, let request = parse(args) else { return }
                self.requests.append(request)
                loom_host_redraw()
            }
        }
        return result
    }

    var keptTargets: [Element] { motions.values.compactMap { $0.target } }

    func cancel(_ scroll: Element) { motions[ObjectIdentifier(scroll)] = nil }

    func update(_ screen: Screen, session: LoomLayoutSession, size: CGSize, time: Double) -> Bool {
        guard !requests.isEmpty || !motions.isEmpty else { return false }
        let pending = requests
        requests.removeAll()
        let kept = session.keptElements
        defer { session.keptElements = kept }
        for request in pending {
            guard let target = find(request.id, session, size),
                  !sequence(first: target, next: { $0.parent }).contains(where: { $0.style.hidden }),
                  let destination = request.destination(from: target, goal: goal(target)),
                  destination.offset.isFinite else { continue }
            let scroll = destination.scroll
            screen.endGlide()
            cancel(scroll)
            let current = position(scroll), end = clamp(scroll, destination.offset)
            let animates = request.animated && !screen.reducesMotion && !scroll.isPager && current != end
            var from = current, to = end
            if !animates || scroll.kind == .scroll {
                move(screen, scroll, end)
                settle(request, target, scroll, screen, session, size)
                guard animates else { continue }
                to = position(scroll)
                from = start(scroll, from: current, to: to, at: time)
                move(screen, scroll, from)
                _ = session.layout(in: size)
            }
            motions[ObjectIdentifier(scroll)] = Motion(scroll: scroll, target: target, request: request, displacement: from - to, to: to, start: time)
        }
        var needsLayout = false
        for (id, var motion) in motions {
            guard let scroll = motion.scroll, let target = motion.target,
                  target.style.id == motion.request.id, screen.fieldIsVisible(target) else {
                motions[id] = nil
                continue
            }
            let curve = scroll.kind == .hscroll ? LoomSlideMotion.curve(over: LoomRevealMotion.duration) : LoomScrollNavigationPlan.spring(duration: LoomRevealMotion.duration)
            let progress = screen.reducesMotion ? 1 : curve.progress(at: time - motion.start)
            motion.to = revisedOffset(motion.request, target, scroll) ?? motion.to
            move(screen, scroll, clamp(scroll, motion.to + motion.displacement * CGFloat(1 - progress)))
            if progress == 1 {
                motions[id] = nil
                settle(motion.request, target, scroll, screen, session, size)
            } else {
                motions[id] = motion
                needsLayout = true
            }
        }
        if needsLayout { _ = session.layout(in: size) }
        return !motions.isEmpty
    }

    private func revisedOffset(_ request: LoomScrollRequest, _ target: Element, _ scroll: Element) -> CGFloat? {
        switch request.target {
        case .offset, .by: return nil
        case .anchor, .reveal:
            guard let destination = request.destination(from: target),
                  destination.scroll === scroll, destination.offset.isFinite else { return nil }
            return clamp(scroll, destination.offset)
        }
    }

    private func settle(_ request: LoomScrollRequest, _ target: Element, _ scroll: Element,
                        _ screen: Screen, _ session: LoomLayoutSession, _ size: CGSize) {
        session.keptElements.append(target)
        _ = session.layout(in: size)
        for _ in 0..<3 {
            guard let end = revisedOffset(request, target, scroll), abs(end - position(scroll)) > 0.5 else { break }
            move(screen, scroll, end)
            _ = session.layout(in: size)
        }
    }

    private func find(_ id: String, _ session: LoomLayoutSession, _ size: CGSize) -> Element? {
        guard let root = session.runtime.root else { return nil }
        func match(_ node: Element) -> Element? {
            if node.style.id == id { return node }
            for child in node.children where node.hostsChosenAlternative(child) {
                if let target = match(child) { return target }
            }
            return nil
        }
        if let element = match(root) { return element }
        var row: Element?
        while let created = session.runtime.realizeRow(withId: id, in: row) {
            session.keptElements.append(created)
            _ = session.layout(in: size)
            if let element = match(root) { return element }
            row = created
        }
        return nil
    }

    private func start(_ scroll: Element, from current: CGFloat, to end: CGFloat, at time: Double) -> CGFloat {
        let plan = LoomScrollNavigationPlan.plan(oldOffset: current, presentedOffset: current, target: end, viewportHeight: scroll.frame.height,
                                                 maxOffset: scroll.maxScrollOffset, replacing: false, contentPositionY: -current,
                                                 duration: LoomRevealMotion.duration, now: time)
        return -plan.startPosition(far: plan.far)
    }

    private func position(_ e: Element) -> CGFloat {
        e.kind == .hscroll ? e.scrollOffset.x : e.scrollOffset.y
    }

    private func goal(_ scroll: Element) -> CGFloat? {
        guard let motion = motions[ObjectIdentifier(scroll)], motion.scroll === scroll,
              let target = motion.target, target.style.id == motion.request.id else { return nil }
        return revisedOffset(motion.request, target, scroll) ?? motion.to
    }

    private func clamp(_ e: Element, _ value: CGFloat) -> CGFloat {
        e.kind == .hscroll ? LoomScrollTargeting.clampedOffset(value, contentLength: e.contentSize.width, viewportLength: e.frame.width) : min(e.maxScrollOffset, max(0, value))
    }

    private func move(_ screen: Screen, _ scroll: Element, _ value: CGFloat) {
        let step = ScrollStep(targetID: scroll.style.id, axis: scroll.kind == .hscroll ? .horizontal : .vertical,
                              newOffset: Double(value), consumed: Double(value - position(scroll)))
        screen.apply(step, to: scroll, fromAction: true)
    }
}
