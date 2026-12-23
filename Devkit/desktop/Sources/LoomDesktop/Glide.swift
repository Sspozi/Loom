import CLoomHost
import Foundation
import LoomCore

struct GlideOwner {
    enum Kind { case scroll, action, field, screen, titles }

    let kind: Kind
    private(set) weak var element: Element?
    private(set) weak var field: Field?
    private(set) weak var screen: Screen?
    var last: CGPoint?
    var time: Double?

    init(_ element: Element, _ kind: Kind) { (self.element, self.kind) = (element, kind) }

    init(screen: Screen) { (self.screen, kind) = (screen, .screen) }

    init?(of id: String?, in elements: [String: Element], field: Field?) {
        if let field {
            (self.field, kind) = (field, .field)
        } else if let e = id.flatMap({ elements[$0] }), !e.isPager {
            (element, kind) = (e, e.kind == .segments ? .titles : .scroll)
        } else {
            return nil
        }
    }

    static func step(_ offset: Double, _ limit: Double, by delta: Double) -> (offset: Double, moves: Bool) {
        let wanted = offset - delta, reached = min(max(0, wanted), max(0, limit))
        return (reached, abs(wanted - reached) <= 1e-6)
    }
}

struct PageSwipe {
    private(set) weak var pager: Element?
    let width: CGFloat
    var samples: [LoomPagingState.Sample] = []
    var cancel: () -> Void = {}

    init(_ pager: Element, width: CGFloat) { (self.pager, self.width) = (pager, width) }
}

extension Screen {
    func cancelScroll() {
        endScrollGesture(.cancelled)
        releaseEdge()
        scrollRouter.reset()
        titleWheel = TitleWheel()
        endGlide()
        painter.swipes.lift(cancelled: true)
        for id in Array(pageSwipes.keys) { settlePage(id, cancelled: true) }
        for child in nested.values { child.cancelScroll() }
    }

    func liftScroll() -> Bool {
        let pending = titleWheel.finish()
        if nested.values.contains(where: { $0.lift() }) { return true }
        if let pending {
            scroll(pending.point, dx: pending.dx, dy: pending.dy, precise: true, isHeldBack: true)
            endScrollGesture(.ended)
        }
        let pages = Array(pageSwipes.keys), still = glideOwner != nil && reducesMotion
        for id in pages { settlePage(id) }
        scrollRouter.reset()
        if still { glideOwner = nil }
        return still || !pages.isEmpty
    }

    func glide(_ p: CGPoint, dx: Double, dy: Double) -> Bool {
        guard dx != 0 || dy != 0 else {
            endGlide()
            return false
        }
        announce(.wheel(dx: dx, dy: dy, precise: true, momentum: true), at: p)
        let moves = moveGlide(p, dx: dx, dy: dy)
        if moves {
            glideOwner?.last = p
            glideOwner?.time = clock.now
        } else {
            glideOwner = nil
        }
        return moves
    }

    func endGlide() {
        guard let owner = glideOwner else { return }
        glideOwner = nil
        if owner.kind == .screen { owner.screen?.endGlide() }
        guard owner.kind == .action, let last = owner.last, let e = owner.element, fieldIsVisible(e), !e.style.disabled,
              let action = e.style.onScroll, let local = window(e).inverse?.apply(last) else { return }
        performScroll(action, on: e, at: local, dx: 0, dy: 0, precise: true, momentum: "ended")
    }

    static var endsScrollAtRest: Bool = {
        #if os(Linux)
        return false
        #else
        return true
        #endif
    }()

    func scrollView(_ found: Element?, at p: CGPoint, dx: Double, dy: Double, precise: Bool) -> Element? {
        if precise {
            scrollPoint = p
            cancelScrollEnd()
            if Self.endsScrollAtRest {
                cancelScrollEnd = clock.schedule(scrollRouter.gestureTimeout) { [weak self] in self?.endScrollGesture(.ended) }
            }
        }
        let wheelLineHeight = 40.0, unit = precise ? 1 : wheelLineHeight
        return deliverScroll(precise ? scrollRoute.isResolved ? .changed : .began : [], to: found, at: p, dx: dx / unit, dy: dy / unit, precise: precise)
    }

    func endScrollGesture(_ phase: LoomEventPhase) {
        for child in nested.values { child.endScrollGesture(phase) }
        guard scrollRoute.isResolved else { return }
        cancelScrollEnd()
        _ = deliverScroll(phase, to: nil, at: scrollPoint, dx: 0, dy: 0, precise: true)
    }

    private func deliverScroll(_ phase: LoomEventPhase, to found: Element?, at p: CGPoint, dx: Double, dy: Double, precise: Bool) -> Element? {
        guard case let .delivers(delivery) = scrollRoute.route(phase: phase, momentum: [], find: { found }) else { return nil }
        let e = delivery.element
        guard fieldIsVisible(e), !e.style.disabled, let action = e.style.onScroll, let local = window(e).inverse?.apply(p) else { return nil }
        performScroll(action, on: e, at: local, dx: dx, dy: dy, precise: precise, phase: delivery.phase)
        return e
    }

    func performScroll(_ action: Int32, on e: Element, at local: CGPoint, dx: Double, dy: Double, precise: Bool, phase: String = "", momentum: String = "") {
        painter.followsPointer = true
        runtime.perform(action: action, on: e, arguments: LoomScrollRoute.arguments(for: e, dx: dx, dy: dy, at: CGPoint(x: logicalX(local.x, in: e), y: Double(local.y)), phase: phase, momentum: momentum, time: clock.now, precise: precise, modifiers: Self.modifiers(0)))
    }

    private func moveGlide(_ p: CGPoint, dx: Double, dy: Double) -> Bool {
        guard let owner = glideOwner, painter.menu == nil else { return false }
        tooltips.dismiss()
        if owner.kind == .screen {
            guard let child = owner.screen, nested.values.contains(where: { $0 === child }) else { return false }
            return child.glide(child.local(p), dx: dx, dy: dy)
        }
        if owner.kind == .field {
            guard let field = owner.field, field === painter.field, let e = field.element else { return false }
            let limit = FieldLayout(e, type, field: field, texts: painter.texts).overflow, step = GlideOwner.step(min(field.scroll, limit), limit, by: dy)
            field.scroll = step.offset
            hoverAfterScroll(p)
            return step.moves
        }
        guard let e = owner.element, fieldIsVisible(e) else { return false }
        if owner.kind == .action {
            guard let action = e.style.onScroll, !e.style.disabled, let local = window(e).inverse?.apply(p) else { return false }
            performScroll(action, on: e, at: local, dx: dx, dy: dy, precise: true, momentum: owner.last == nil ? "began" : "changed")
            hoverAfterScroll(p)
            return true
        }
        if owner.kind == .titles {
            let offset = painter.strip(e).offset
            painter.scrollTitles(e, to: offset - CGFloat(e.rightToLeft ? -dx : dx))
            hoverAfterScroll(p)
            return painter.strip(e).offset != offset
        }
        guard e.kind == .hscroll || ScrollBar.scrolls(e) else { return false }
        let vertical = e.kind != .hscroll, wheel = !vertical && !e.style.stripWheel && dy != 0, delta = vertical || wheel ? dy : dx
        let limit = vertical ? e.maxScrollOffset : e.contentSize.width - e.frame.width
        let step = GlideOwner.step(Double(vertical ? e.scrollOffset.y : e.scrollOffset.x), Double(limit), by: delta)
        scrollLive(ScrollStep(targetID: "", axis: vertical ? .vertical : .horizontal, newOffset: step.offset, consumed: 0), on: e, precise: true)
        if vertical, !step.moves {
            endLiveScroll()
            bounceEdge(e, at: p, by: dy, since: owner.time)
        }
        hoverAfterScroll(p)
        return step.moves
    }

    func swipe(_ pager: Element, to x: CGFloat) {
        let width = pager.pageWidth
        guard width > 0 else { return }
        let selected = pager.selectedPage, id = ObjectIdentifier(pager)
        let offset = max(-width, min(width, pager.pagerOffset(showing: x)))
        var swipe = pageSwipes[id] ?? PageSwipe(pager, width: width)
        swipe.cancel()
        swipe.samples.append(LoomPagingState.Sample(timestamp: clock.now, delta: Double(offset - pager.pagerOffset)))
        swipe.samples.removeAll { clock.now - $0.timestamp > LoomPagingState.velocityWindow }
        swipe.cancel = clock.schedule(scrollRouter.gestureTimeout) { [weak self] in self?.settlePage(id) }
        pageSwipes[id] = swipe
        pager.pagerOffset = offset
        pager.pagerKeep = LoomPagingState.neighbor(of: selected, offset: Double(offset)) ?? -1
        pager.scrollOffset.x = LayoutEngine.pagerScroll(pager, page: selected, offset: offset, width: width)
        firePage(pager, position: CGFloat(selected) - offset / width, animated: false)
    }

    private func settlePage(_ id: ObjectIdentifier, cancelled: Bool = false) {
        guard let swipe = pageSwipes.removeValue(forKey: id) else { return }
        swipe.cancel()
        guard let pager = swipe.pager, pager.parent != nil || pager === runtime.root else { return }
        let selected = pager.selectedPage, velocity = LoomPagingState.velocity(at: clock.now, samples: swipe.samples)
        let target = max(0, min(pager.pageCount - 1, LoomPagingState.target(selected: selected, offset: Double(pager.pagerOffset), width: Double(swipe.width), velocity: velocity)))
        pager.revealAnimationFrom = pager.scrollOffset.x
        pager.pagerOffset = 0
        pager.scrollOffset.x = LayoutEngine.pagerRest(pager, page: selected, width: swipe.width)
        if cancelled {
            pager.pagerKeep = -1
            loom_host_redraw()
        } else if target != selected {
            if pager.style.binding != nil {
                runtime.writeBinding(pager, .int(target))
            } else if let action = pager.style.onChange {
                runtime.perform(action: action, on: pager, arguments: [.int(target)], directInput: true)
            }
            relayout()
        }
        firePage(pager, position: CGFloat(pager.selectedPage), animated: true)
        loom_host_redraw()
    }
}
