import LoomCore

extension LoomView: LoomPendingRevealHost {}

extension LoomView {
    static var revealSerial = 0

    public func pulseFocus(id: String, since: TimeInterval) {
        if hasPendingUpdate { updateNow() }
        guard let layer = element(id: id)?.renderObject as? LoomLayer else { return }
        LoomRevealMotion.pulse(layer, since: since)
    }

    public func contentOffset(of id: String, in scroll: Element) -> CGFloat? {
        guard let row = LoomRevealRow.find({ LoomRevealRow.descendant(id, of: scroll) }, make: { runtime.realizeRow(withId: id) != nil }, update: { updateNow() }) else { return nil }
        return LoomRevealRuntimePlan.revealContentOffset(rowMinY: absoluteFrame(row).minY, scrollMinY: absoluteFrame(scroll).minY, scrollOffsetY: scroll.scrollOffset.y)
    }

    @discardableResult
    public func reveal(id: String, animated: Bool = true, flash: Bool = true) -> Bool {
        cancelPendingMinimalReveal()
        guard let row = LoomRevealRow.find({ element(id: id) }, make: { runtime.realizeRow(withId: id) != nil }, update: { updateNow() }) else { return false }
        guard let scroll = LoomRevealFlashGeometry.scrollAncestor(row) else {
            if flash { flashRow(row, in: nil, delay: 0) }
            return true
        }
        let layer = scroll.renderObject as? ScrollLayer
        layer?.cancelReveal(keepMotion: true)
        let frame = LoomRevealFlashGeometry.revealRowFrame(row, absoluteFrame: absoluteFrame)
        let step = LoomRevealRow.step(to: frame, in: scroll, viewport: absoluteFrame(scroll), scale: window?.loomRasterScale ?? LoomRevealRuntimePlan.defaultRasterScale,
                                      shownOffset: animated ? layer.map { scroll.scrollOffset.y + $0.residualOffsetY() } : nil)
        guard case let .glides(target, from, near) = step, let layer else {
            if case let .jumps(target) = step { self.scroll(scroll, toOffset: target, animated: false) }
            if flash { flashRow(row, in: scroll, delay: 0) }
            return true
        }
        if !near { layer.dropResiduals() }
        let p0 = LoomRevealRuntimePlan.startPosition(near: near, currentPositionY: layer.content.position.y, fromOffset: from)
        layer.revealFrom = CGPoint(x: scroll.scrollOffset.x, y: from)
        layer.revealTarget = target
        releaseHeldPositionForNavigation(scroll)
        navigateScroll(scroll, by: target - scroll.scrollOffset.y)
        guard scroll.scrollOffset.y == target else {
            layer.cancelReveal(keepMotion: true)
            installScrollFlight(layer, bottom: false, target: scroll.scrollOffset.y, from: p0, to: -target,
                                duration: LoomRevealMotion.duration, timing: LoomView.scrollTiming)
            if flash { flashRow(row, in: scroll, delay: 0) }
            return true
        }
        animateReveal(row, in: scroll, layer: layer, target: target, fromPosition: p0, near: near, flash: flash)
        return true
    }

    func anchorDuringScale(_ row: Element, at center: CGFloat) {
        guard let scroll = LoomRevealFlashGeometry.scrollAncestor(row) else { return }
        let frame = absoluteFrame(row)
        let viewport = absoluteFrame(scroll)
        scroll.scrollOffset.y = LoomRevealRuntimePlan.anchoredScrollOffset(
            frameMidY: frame.midY,
            viewportMinY: viewport.minY,
            viewportMaxY: viewport.maxY,
            frameHeight: frame.height,
            insetTop: scroll.contentInsetTop,
            insetBottom: scroll.contentInsetBottom,
            currentOffset: scroll.scrollOffset.y,
            center: center,
            scale: renderer.scale,
            maxScrollOffset: scroll.maxScrollOffset
        )
    }

    func revealMinimally(id: String, edge: LoomRevealEdge, previous: String?) {
        updateForMinimalReveal()
        guard let row = element(id: id), let scroll = LoomMinimalRevealAlignment.scroll(hiding: row) else { return }

        if let previous, element(id: previous) == nil, runtime.realizeRow(withId: previous) != nil { updateNow() }
        let previousRow = previous.flatMap { element(id: $0) }
        let layer = scroll.renderObject as? ScrollLayer
        let startPosition = layer?.content.position.y ?? 0
        let presented = layer.map { scroll.scrollOffset.y + $0.residualOffsetY() }
        let alignment = LoomMinimalRevealAlignment(row: row, scroll: scroll, edge: edge, previous: previousRow, presentedOffset: presented)
        guard let target = alignment.nextOffset else { return }

        layer?.cancelReveal(keepMotion: true)
        releaseHeldPositionForNavigation(scroll)
        navigateScroll(scroll, by: target - scroll.scrollOffset.y, aligning: alignment)
        guard let layer, layer.minimalRevealActive, let start = alignment.animationStart() else { return }
        let settledTarget = scroll.scrollOffset.y
        animateReveal(row, in: scroll, layer: layer, target: settledTarget, fromPosition: LoomRevealRuntimePlan.startPosition(near: start.near, currentPositionY: startPosition, fromOffset: start.offset), near: start.near, flash: false)
    }

    private func animateReveal(_ row: Element, in scroll: Element, layer: ScrollLayer, target: CGFloat, fromPosition p0: CGFloat, near: Bool, flash: Bool) {
        LoomView.revealSerial &+= 1
        layer.installReveal(from: p0, to: target, near: near, offset: scroll.scrollOffset.y, serial: LoomView.revealSerial) { [weak self, weak scroll] in
            guard let self, let scroll else { return }
            self.applyScroll(scroll)
        }
        if flash {
            let pending = flashRow(row, in: scroll, delay: near ? 0 : LoomRevealMotion.duration)
            if !near { layer.pendingRevealFlash = pending }
        }
    }

    public func revealWhenReady(id: String, flash: Bool = true) {
        pendingReveal = LoomPendingReveal(id: id, mode: .centered(flash: flash))
        schedulePendingReveal()
    }

    public func revealMinimalWhenReady(id: String, edge: String, previous: String? = nil) {
        revealMinimalWhenReady(id: id, edge: edge, previous: previous, placementCompletion: nil)
    }

    public func revealMinimalWhenReady(id: String, edge: String, previous: String? = nil, placementCompletion: (() -> Void)?) {
        cancelPendingMinimalReveal()
        guard let edge = LoomRevealEdge(rawValue: edge) else {
            placementCompletion?()
            return
        }
        pendingReveal = LoomPendingReveal(id: id, mode: .minimal(edge: edge, previous: previous), placementCompletion: placementCompletion)
        schedulePendingReveal()
    }

    @discardableResult
    private func flashRow(_ row: Element, in scroll: Element?, delay: Double) -> LoomHostLayer {
        let (host, frame) = LoomRevealFlashGeometry.placement(
            row: row, scroll: scroll, boundsWidth: bounds.width, content: content, absoluteFrame: absoluteFrame,
            cardHost: { element in (element.renderObject as? LoomLayer).flatMap { $0 is FlatLayer ? nil : $0 } },
            scrollHost: { ($0.renderObject as? ScrollLayer)?.content }
        )
        let flash = LoomRevealMotion.flash(frame: frame, color: theme.colorOrNil(.token("focus")) ?? theme.color(nil, default: "accent").copy(alpha: LoomRevealRuntimePlan.fallbackFocusAlpha), delay: delay, in: host)
        (host as? LoomLayer)?.revealFlash = flash
        return flash
    }
}
