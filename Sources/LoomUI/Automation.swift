import AppKit
import LoomCore

extension CALayer: InspectionOutlineLayer {}

extension LoomView {
    @_spi(LoomTools) public func tap(_ element: Element, at local: CGPoint? = nil) {
        activate(element, at: local)
    }

    @_spi(LoomTools) public func findTappable(_ query: String) -> Element? {
        AutomationInspectionPolicy.findTappable(in: runtime.root, query: query, isInteractive: isInteractive)
    }

    @_spi(LoomTools) public func inspectionRows() -> [[String: Any]] { inspectionOfEverything() }

    @_spi(LoomTools) public func layoutFindings(safeArea: CGRect? = nil) -> [[String: Any]] {
        LoomElementIndex(inspectionRows()).validate(safeArea: safeArea ?? bounds, dark: theme.isDark)
    }

    @_spi(LoomTools) public func agentTree(limit: Int, details: Bool = false, element: String? = nil, question: String? = nil, tokens: Int = 8000, analysis: Bool = false) -> [[String: Any]] {
        inspectionTree(ElementInspectionQuery(limit: limit, details: details, element: element, question: question, tokens: tokens, analysis: analysis))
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

    @_spi(LoomTools) public func snapshotPNG(scale: CGFloat, drawsNativeControls: Bool = false) -> Data? {
        snapshotImage(scale: scale, drawsNativeControls: drawsNativeControls).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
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

    @_spi(LoomTools) public func snapshotImage(scale: CGFloat, drawsNativeControls: Bool = false, space: CGColorSpace = LoomRasterSpace.sRGB) -> CGImage? {
        let size = bounds.size
        guard let (w, h, scale) = AutomationSnapshotPlan.viewPixels(size: size, scale: scale) else { return nil }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(theme.color(nil, default: "background"))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        if content.isGeometryFlipped == false && isFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        CATransaction.flush()
        if !renderer.metalGlass.isEmpty {
            renderer.drawMetalGlass(still: true)
            CATransaction.flush()
        }
        if LoomMetalGlass.enabled {
            LoomMetalLens.drawAll()
            CATransaction.flush()
        }
        belowView?.content.render(in: ctx)
        let reordered = LoomView.orderSublayersByZPosition(content)
        content.render(in: ctx)
        if !reordered.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (layer, sublayers) in reordered { layer.sublayers = sublayers }
            CATransaction.commit()
        }
        var raisedViews: [NSView] = []
        if let raisedView { raisedViews.append(raisedView) }
        for container in mediaContainers.values where container.superview === self {
            if let raised = container.document.raised, raised.superview === container.document { raisedViews.append(raised) }
        }
        for v in scrollRaisedViews.values {
            if let container = v.superview?.superview, container.superview === self { raisedViews.append(v) }
        }
        if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { view in !raisedViews.contains { view.isDescendant(of: $0) } } }
        if let raisedView {
            raisedView.content.render(in: ctx)
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: raisedView) } }
        }
        for container in mediaContainers.values where container.superview === self {
            guard let raised = container.document.raised, raised.superview === container.document else { continue }
            let origin = CGPoint(x: container.frame.minX + container.document.frame.minX, y: container.frame.minY + container.document.frame.minY)
            ctx.saveGState()
            ctx.clip(to: container.frame)
            ctx.translateBy(x: origin.x, y: origin.y)
            raised.content.render(in: ctx)
            ctx.restoreGState()
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: raised) } }
        }
        for v in scrollRaisedViews.values {
            guard let container = v.superview?.superview, container.superview === self else { continue }
            let origin = v.convert(CGPoint.zero, to: self)
            ctx.saveGState()
            ctx.clip(to: container.frame)
            ctx.translateBy(x: origin.x, y: origin.y)
            v.content.render(in: ctx)
            ctx.restoreGState()
            if drawsNativeControls { drawNativeControls(in: ctx, scale: scale) { $0.isDescendant(of: v) } }
        }
        return ctx.makeImage()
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

    private func drawNativeControls(in ctx: CGContext, scale: CGFloat, where included: (NSView) -> Bool) {
        let flippedSpace = content.isGeometryFlipped == false && isFlipped
        var seen = Set<ObjectIdentifier>()
        let views = natives.values.map(\.view) + fields.values.map { $0 as NSView }
        for view in views where included(view) && seen.insert(ObjectIdentifier(view)).inserted {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0, view.isDescendant(of: self), view.bounds.width > 0, view.bounds.height > 0 else { continue }
            let visible = view.visibleRect
            guard !visible.isEmpty, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((view.bounds.width * scale).rounded(.up)),
                                                               pixelsHigh: Int((view.bounds.height * scale).rounded(.up)), bitsPerSample: 8, samplesPerPixel: 4,
                                                               hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { continue }
            rep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let image = rep.cgImage else { continue }
            let frame = view.convert(view.bounds, to: self)
            let clip = view.convert(visible, to: self)
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.setAlpha(view.alphaValue)
            if flippedSpace == view.isFlipped {
                ctx.translateBy(x: frame.minX, y: frame.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(origin: .zero, size: frame.size))
            } else {
                ctx.draw(image, in: frame)
            }
            ctx.restoreGState()
        }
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

    @_spi(LoomTools) public func automationKey(_ name: String) -> Bool {
        guard let chord = LoomKeyChord(name) else { return false }
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: chord.modifiers.rawValue), timestamp: 0,
                                          windowNumber: window?.windowNumber ?? 0, context: nil, characters: chord.characters,
                                          charactersIgnoringModifiers: chord.characters, isARepeat: false, keyCode: chord.keyCode) else { return false }
        keyDown(with: event)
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

public struct AssistantDropTarget {
    public let id: String
    public let zone: AssistantContextZone
    public let chipLabel: String
    public let title: String
    public let symbol: String
    public let highlightRectInWindow: NSRect
    public let cornerRadius: CGFloat
    public weak var view: NSView?
    public weak var window: NSWindow?
    public let conversationKey: String?
    public let contextSummary: () -> String?
    public let metadata: [String: String]

    public var chipTitle: String {
        AssistantContextPolicy.chipTitle(chipLabel)
    }

    public var highlightRectInScreen: NSRect? {
        guard let window, !highlightRectInWindow.isEmpty else { return nil }
        return window.convertToScreen(highlightRectInWindow)
    }

    public init(
        id: String,
        zone: AssistantContextZone,
        chipLabel: String,
        title: String,
        symbol: String? = nil,
        highlightRectInWindow: NSRect,
        cornerRadius: CGFloat = 10,
        view: NSView?,
        window: NSWindow? = nil,
        conversationKey: String? = nil,
        metadata: [String: String] = [:],
        contextSummary: @escaping () -> String?
    ) {
        self.id = id
        self.zone = zone
        self.chipLabel = chipLabel
        self.title = title
        self.symbol = AssistantContextPolicy.defaultSymbol(symbol, for: zone)
        self.highlightRectInWindow = highlightRectInWindow
        self.cornerRadius = cornerRadius
        self.view = view
        self.window = window ?? view?.window
        self.conversationKey = conversationKey
        self.metadata = metadata
        self.contextSummary = contextSummary
    }
}

public protocol AssistantContextProviding: AnyObject {
    func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget?
    func assistantDefaultContextTarget() -> AssistantDropTarget?
}

public extension AssistantContextProviding {
    func assistantDefaultContextTarget() -> AssistantDropTarget? {
        nil
    }
}

public final class AssistantContextAttachmentBox: NSObject {
    weak var provider: (any AssistantContextProviding)?

    init(_ provider: any AssistantContextProviding) {
        self.provider = provider
    }
}

private var assistantContextProviderAssociationKey: UInt8 = 0

public extension NSView {
    var assistantContextProvider: (any AssistantContextProviding)? {
        get {
            (objc_getAssociatedObject(self, &assistantContextProviderAssociationKey) as? AssistantContextAttachmentBox)?.provider
        }
        set {
            objc_setAssociatedObject(
                self,
                &assistantContextProviderAssociationKey,
                newValue.map(AssistantContextAttachmentBox.init),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }
}

public enum AssistantContextResolver {
    public static var windowProviders: [(NSWindow, NSPoint) -> AssistantDropTarget?] = []

    public static func resolve(in window: NSWindow, atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        if let content = window.contentView {
            let hitPoint = content.superview.map { $0.convert(point, from: nil) } ?? content.convert(point, from: nil)
            var current = content.hitTest(hitPoint)
            while let view = current {
                if let provider = view as? AssistantContextProviding,
                   let target = provider.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let attached = view.assistantContextProvider,
                   let target = attached.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let responder = view.nextResponder as? AssistantContextProviding,
                   let target = responder.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                current = view.superview
            }
            if let target = resolveInSubtree(content, atWindowPoint: point) {
                return target
            }
        }
        if let provider = window as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let provider = window.windowController as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let provider = window.contentViewController as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let content = window.contentView, let provider = content as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        for provider in windowProviders {
            if let target = provider(window, point) {
                return target
            }
        }
        return nil
    }

    private static func resolveInSubtree(_ view: NSView, atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        guard !view.isHidden, AssistantContextPolicy.isVisibleAlpha(view.alphaValue) else { return nil }
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local) else { return nil }
        for child in view.subviews.reversed() {
            if let found = resolveInSubtree(child, atWindowPoint: point) {
                return found
            }
        }
        if let provider = view as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let attached = view.assistantContextProvider,
           let target = attached.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        return nil
    }
}

extension LoomScreenReport {
    static func isSecureInput(_ view: NSView) -> Bool {
        if view is NSSecureTextField {
            return true
        }
        if let field = view as? NSTextField, field.cell is NSSecureTextFieldCell {
            return true
        }
        if let input = view as? NSTextView, let owner = input.delegate as? NSView, owner !== input, isSecureInput(owner) {
            return true
        }
        return view.accessibilitySubrole() == .secureTextField
    }

    public static func visibleTexts(in root: NSView, skipping: [NSView] = [], limit: Int = 120) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func walk(_ view: NSView) {
            guard result.count < limit, !view.isHidden, AssistantContextPolicy.isVisibleAlpha(view.alphaValue), !skipping.contains(where: { $0 === view }), view.convert(view.bounds, to: root).intersects(root.bounds) else {
                return
            }
            guard !isSecureInput(view) else {
                return
            }
            var text: String?
            if let label = view as? LoomAttributedText {
                text = label.displayedText
            } else if let loom = view as? LoomView, loom.trust == .app,
                      let state = loom.runtime.document.meta["agentVisibleTextState"]?.asString {
                text = loom.runtime.value(of: state)?.asString
            } else if let field = view as? NSTextField {
                text = field.stringValue
            } else if let input = view as? NSTextView {
                text = input.string
            }
            AssistantContextPolicy.appendVisibleText(text, into: &result, seen: &seen, limit: limit)
            view.subviews.forEach(walk)
        }
        walk(root)
        return result
    }
}
