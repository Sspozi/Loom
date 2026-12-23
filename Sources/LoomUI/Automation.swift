import Foundation
import LoomCore

extension CALayer: InspectionOutlineLayer {}

extension LoomView {
    @_spi(LoomTools) public func tap(_ element: Element, at local: CGPoint? = nil) {
        activate(element, at: local)
    }

    @_spi(LoomTools) public func findTappable(_ query: String) -> Element? {
        AutomationInspectionPolicy.findTappable(in: runtime.root, query: query, isInteractive: isInteractive)
    }

    @_spi(LoomTools) public func inspectionRows() -> [[String: Any]] { LoomViewInspection(self).inspectionOfEverything() }

    @_spi(LoomTools) public func layoutFindings(safeArea: CGRect? = nil) -> [[String: Any]] {
        LoomElementIndex(inspectionRows()).validate(safeArea: safeArea ?? bounds, dark: theme.isDark)
    }

    @_spi(LoomTools) public func agentTree(limit: Int, details: Bool = false, element: String? = nil, question: String? = nil, tokens: Int = 8000, analysis: Bool = false) -> [[String: Any]] {
        LoomViewInspection(self).inspectionTree(ElementInspectionQuery(limit: limit, details: details, element: element, question: question, tokens: tokens, analysis: analysis))
    }

    @_spi(LoomTools) public static func withSoftwareSnapshot<T>(_ body: () throws -> T) rethrows -> T {
        let glassTemplates = LoomGlassTemplates.available
        let glassCache = LoomGlassTemplates.cache
        let segmentsLens = LoomSegmentsLens.enabled
        let pieReduceMotion = PieChartLayer.reduceMotion
        let samples = LoomSampledKeyframes.enabled
        let metalStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = true
        LoomSampledKeyframes.enabled = false
        LoomGlassTemplates.available = false
        LoomGlassTemplates.cache = [:]
        LoomSegmentsLens.enabled = { false }
        PieChartLayer.reduceMotion = { true }
        defer {
            LoomGlassTemplates.available = glassTemplates
            LoomGlassTemplates.cache = glassCache
            LoomSegmentsLens.enabled = segmentsLens
            PieChartLayer.reduceMotion = pieReduceMotion
            LoomSampledKeyframes.enabled = samples
            LoomMetalGlass.stills = metalStills
        }
        return try body()
    }

    @_spi(LoomTools) @discardableResult public func glassSegmentsPointer(id: String, phase: Int, x: CGFloat, y: CGFloat) -> Int? {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        guard let l = found?.renderObject as? SegmentsLayer, let native = l.native else { return nil }
        let cs = native.layout.controlSize
        let p = AutomationActionPolicy.pointerPoint(x: x, y: y, bounds: l.bounds.size, control: cs)
        switch AutomationActionPolicy.pointerPhase(phase) {
        case .press: l.press(at: p)
        case .drag: l.drag(to: p)
        case .hover: l.hover(at: p)
        case .endHover: l.hover(at: nil)
        case .release: return l.release(at: p)?.index
        }
        return nil
    }

    @_spi(LoomTools) @discardableResult public func glassSegmentsSelect(id: String, index: Int, animated: Bool) -> Bool {
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        guard let l = found?.renderObject as? SegmentsLayer, let native = l.native else { return false }
        native.select(index, animated: animated)
        return true
    }

    @_spi(LoomTools) public func metalGlassFrame(force: Bool = true) -> (seconds: Double, drawn: Int) {
        if force {
            for g in renderer.metalGlass.groups.values { g.dirty = true }
            for c in renderer.metalGlass.controls.values { c.dirty = true }
        }
        let t = CACurrentMediaTime()
        let drawn = renderer.drawMetalGlass(still: false)
        return (CACurrentMediaTime() - t, drawn)
    }

    @_spi(LoomTools) public var metalGlassStats: [String: Double] {
        let b = renderer.metalGlass
        let capture = b.groups.values.map(\.lastCaptureSeconds)
        let gpu = b.groups.values.map(\.lastGPUSeconds) + b.controls.values.map(\.lastGPUSeconds)
        let copied = b.groups.values.map(\.lastCopiedLayers)
        return AutomationActionPolicy.metalGlassStats(groupCount: b.groups.count, sharedCount: b.groups.values.filter { $0.contentKey != nil }.count,
                                                      controlCount: b.controls.count, captureSeconds: capture, gpuSeconds: gpu,
                                                      copiedLayers: copied, passes: b.passes, watching: b.stopFrames != nil,
                                                      busy: b.busy, idleFrames: b.idleFrames)
    }

    func drawInspectionOutlines(_ groups: [RenderedInspection.Group]) {
        let host = content.sublayers?.first { $0.name == "loom.inspect" } ?? CALayer()
        if host.superlayer == nil {
            host.name = "loom.inspect"
            host.zPosition = 2000
            content.addSublayer(host)
        }
        LoomLayerTransaction.still {
            host.frame = content.bounds
            RenderedInspection.outline(groups, layers: host.sublayers ?? [], frame: renderedFrame) {
                let layer = CALayer()
                layer.borderWidth = 1
                host.addSublayer(layer)
                return layer
            }
        }
    }

    static func orderSublayersByZPosition(_ root: CALayer) -> [(CALayer, [CALayer])] {
        var changed: [(CALayer, [CALayer])] = []
        func visit(_ layer: CALayer) {
            guard let sublayers = layer.sublayers else { return }
            sublayers.forEach(visit)
            guard let order = AutomationSnapshotPlan.changedOrder(zPositions: sublayers.map { Double($0.zPosition) }) else { return }
            changed.append((layer, sublayers))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers = order.map { sublayers[$0] }
            CATransaction.commit()
        }
        visit(root)
        return changed
    }


}


extension LoomView {
    private func reach(_ element: Element) -> LoomElementReach {
        LoomElementReach(element, in: bounds) { self.drawnFrameInRoot($0) }
    }

    private static let reachAdvice = LoomElementReach.Advice(outside: "scroll to it with scroll(…) or set width and height in the mock file",
                                                             clipped: "scroll to it with scroll(…, id:)")

    @_spi(LoomTools) public func automationVisible(_ element: Element) -> Bool { reach(element).isVisible }

    @_spi(LoomTools) public func automationHiddenReason(_ element: Element) -> String? {
        reach(element).hiddenReason(Self.reachAdvice)
    }

    @_spi(LoomTools) public func automationSelect(_ element: Element, index: Int) -> Bool {
        guard AutomationActionPolicy.canSelect(isSegments: element.kind == .segments, disabled: element.style.disabled, busy: isBusy(element)) else { return false }
        pickSegment(element, index, changed: Double(index) != element.style.value.rounded(.towardZero))
        return true
    }

    @_spi(LoomTools) public func automationMove(_ element: Element, to index: Int) -> String? {
        let row = reorderItem(containing: element)
        let from = row.flatMap { reorderIndex($0.forEach, $0.group) }
        let range: ClosedRange<Int>? = if let row, let from { moveRange(row.forEach, around: from) } else { nil }
        switch AutomationActionPolicy.moveDecision(reordering: reorder != nil, busy: isBusy(element), hasRow: row != nil, from: from, range: range, index: index) {
        case let .failure(message): return message
        case .noChange: return nil
        case .proceed: break
        }
        guard let row, let from else { return nil }
        let forEach = row.forEach
        guard runtime.moveRow(forEach, from: from, to: index) else { return "the loop refused the move" }
        updateForReorder(animation: 0, curve: nil)
        runtime.performMove(forEach, from: from, to: index)
        return nil
    }

    @_spi(LoomTools) public func automationPinShift(_ element: Element) -> CGFloat {
        var shifts: [CGFloat] = []
        var child = element
        var parent = element.parent
        while let x = parent {
            if let pin = x.pinnedRow, pin.row === child { shifts.append(pin.dy) }
            child = x
            parent = x.parent
        }
        return AutomationActionPolicy.pinShift(shifts)
    }

    @_spi(LoomTools) public func automationTapProblem(_ element: Element) -> String? {
        reach(element).tapProblem(Self.reachAdvice, responds: isInteractive)
    }

    @_spi(LoomTools) public func developerTapTarget(at point: CGPoint) -> Element? {
        hit(runtime.root, point) { !($0.style.id.isEmpty || $0.style.secure) && self.isInteractive($0) }?.0
    }

    @_spi(LoomTools) public func automationTap(_ element: Element, at local: CGPoint? = nil) -> Bool {
        guard automationVisible(element) else { return false }
        if element.style.disabled && element.kind == .button { return true }
        guard isInteractive(element) else { return element.style.disabled }
        tap(element, at: local)
        return true
    }

    @_spi(LoomTools) public func automationType(_ input: String, into element: Element) -> Bool {
        if !element.style.secretField.isEmpty { return automationTypeSecret(input, into: element) }
        guard AutomationActionPolicy.canType(visible: automationVisible(element), disabled: element.style.disabled,
                                             isTextField: element.kind == .textField || element.kind == .searchField,
                                             hasBindingOrChange: element.style.binding != nil || element.style.onChange != nil) else { return false }
        let value = Value.string(element.style.text + input)
        if element.style.binding != nil {
            runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            runtime.perform(action: action, on: element, arguments: [value])
        }
        return true
    }

    @_spi(LoomTools) public func automationLayerCounts() -> (layers: Int, flat: Int) {
        func count(_ layer: CALayer) -> (Int, Int) {
            (layer.sublayers ?? []).reduce((1, layer is FlatLayer ? 1 : 0)) { sum, layer in
                let child = count(layer)
                return (sum.0 + child.0, sum.1 + child.1)
            }
        }
        return count(content)
    }
}
